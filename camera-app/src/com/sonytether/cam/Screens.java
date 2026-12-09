package com.sonytether.cam;

import com.sony.scalar.hardware.avio.DisplayManager;

/**
 * Which screen is showing the app: monitor or viewfinder. In an app the eye sensor never arrives as a key and the
 * camera does not switch by itself, so this asks the sensor a few times a second (ScalarInput.getKeyStatus, the
 * firmware's own query) and moves the output to the viewfinder while an eye is there. Main thread only.
 */
final class Screens {
    static final int EYE_SENSOR = 519;
    private DisplayManager dm;
    private Runnable onChange;
    private final android.os.Handler main = new android.os.Handler();
    private java.lang.reflect.Method keyStatus;   // ScalarInput.getKeyStatus(int): not in the build stubs
    private int eyeWas = -1;
    private boolean eyeLogged;
    private final Runnable poll = new Runnable() {
        public void run() {
            int now = eyeStatus();
            if (now >= 0 && now != eyeWas) {
                if (eyeWas >= 0 || now == 1) eye(now == 1);
                eyeWas = now;
                if (onChange != null) onChange.run();
            }
            if (dm != null) main.postDelayed(this, 120);
        }
    };

    void setOnChange(Runnable r) { onChange = r; }

    boolean finder() { return String.valueOf(active()).contains("FINDER"); }

    void open() {
        try {
            dm = new DisplayManager();
            dm.setDisplayStatusListener(new DisplayManager.DisplayEventListener() {
                public void onDeviceStatusChanged(int event) {
                    Log.i("display: event " + event + ", now " + active());
                    if (onChange != null) onChange.run();
                }
            });
            Log.i("display: open, now " + active());
            try { keyStatus = Class.forName("com.sony.scalar.sysutil.ScalarInput").getMethod("getKeyStatus", int.class); }
            catch (Throwable t) { Log.e("eye sensor query", t); }
            eyeWas = -1;
            eyeLogged = false;
            main.post(poll);
        } catch (Throwable t) { Log.e("display open", t); dm = null; }
    }

    /** eye at the viewfinder (true) or away from it (false) */
    void eye(boolean near) {
        if (dm == null) return;
        try {
            dm.switchDisplayOutputTo(near ? DisplayManager.DEVICE_ID_FINDER : DisplayManager.DEVICE_ID_PANEL);
            Log.i("display: eye " + (near ? "near" : "away") + ", now " + active());
        } catch (Throwable t) { Log.e("display switch", t); }
    }

    /** 1 eye at the viewfinder, 0 not, -1 unknown */
    private int eyeStatus() {
        if (keyStatus == null) return -1;
        try {
            Object k = keyStatus.invoke(null, EYE_SENSOR);
            int valid = k.getClass().getField("valid").getInt(k), status = k.getClass().getField("status").getInt(k);
            if (eyeWas == -1 && !eyeLogged) { eyeLogged = true; Log.i("eye sensor: valid " + valid + ", status " + status + ", display " + active()); }
            if (valid != 1) return -1;
            return k.getClass().getField("status").getInt(k) == 1 ? 1 : 0;
        } catch (Throwable t) { keyStatus = null; Log.e("eye sensor", t); return -1; }
    }

    String active() {
        try { return dm == null ? "?" : dm.getActiveDevice(); } catch (Throwable t) { return "?"; }
    }

    // ------------------------------------------------------------ viewfinder by hand
    /**
     * The camera's own "active display" setting (settings store 0x010708e0: 01 viewfinder, 02 monitor), as the A6000's
     * EVFToggle app uses it; a read-only scan found the same slot holding 02 on this a6500. In an app the eye sensor
     * never reaches us, so a button moves the picture instead. The value found on open is put back on close.
     */
    static final int ACTIVE_DISPLAY = 0x010708e0, VIEWFINDER = 0x01, MONITOR = 0x02;
    private int displayAtOpen = -1;
    private Runnable wake;              // a short focus run: the viewfinder comes on at the next camera activity

    void setWake(Runnable r) { wake = r; }

    void toggleFinder() {
        try {
            int now = com.voxivoid.recipelab.NativeBackup.readByte(ACTIVE_DISPLAY) & 0xff;
            if (displayAtOpen < 0) displayAtOpen = now;
            int want = now == VIEWFINDER ? MONITOR : VIEWFINDER;
            com.voxivoid.recipelab.NativeBackup.writeByte(ACTIVE_DISPLAY, want);
            Log.i("finder: 0x010708e0 " + now + " -> " + want + ", display " + active());
            // With the setting on viewfinder the monitor goes dark at once and the viewfinder lights with an eye at it
            // or at the next camera activity (a half-press or a focus run did it). switchDisplayOutputTo(FINDER) sent
            // it straight back to the monitor, so only a short focus run wakes it.
            if (want == VIEWFINDER && wake != null) main.postDelayed(new Runnable() { public void run() {
                if (finder()) return;
                Log.i("finder: dark, waking it with a focus run");
                wake.run();
            } }, 120);
            main.postDelayed(new Runnable() { public void run() {
                Log.i("finder: after 1 s display " + active());
                if (onChange != null) onChange.run();
            } }, 1000);
        } catch (Throwable t) { Log.e("finder toggle", t); }
    }

    /** put the setting back as it was when the app opened */
    private void restoreFinder() {
        if (displayAtOpen < 0) return;
        try {
            com.voxivoid.recipelab.NativeBackup.writeByte(ACTIVE_DISPLAY, displayAtOpen);
            Log.i("finder: restored 0x010708e0 to " + displayAtOpen);
        } catch (Throwable t) { Log.e("finder restore", t); }
        displayAtOpen = -1;
    }

    void close() {
        restoreFinder();
        main.removeCallbacks(poll);
        if (dm == null) return;
        try { dm.switchDisplayOutputTo(DisplayManager.DEVICE_ID_PANEL); } catch (Throwable t) {}
        try { dm.releaseDisplayStatusListener(); } catch (Throwable t) {}
        try { dm.finish(); } catch (Throwable t) {}
        dm = null;
    }
}
