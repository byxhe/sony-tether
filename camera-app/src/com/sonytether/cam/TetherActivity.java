package com.sonytether.cam;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.view.View;
import android.widget.LinearLayout;
import android.hardware.Camera;
import android.net.wifi.WifiInfo;
import android.net.wifi.WifiManager;
import android.os.Bundle;
import android.os.Environment;
import android.os.Handler;
import android.text.format.Formatter;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.widget.FrameLayout;
import android.widget.TextView;

import com.sony.scalar.hardware.CameraEx;
import com.sony.scalar.sysutil.ScalarInput;
import com.sony.scalar.sysutil.ScalarProperties;

import java.io.File;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/**
 * Tether Cam: serves live view and every new photo to the phone app over Wi-Fi.
 * ENTER opens the camera's Wi-Fi settings (register the phone's hotspot there once); DOWN shows the detailed log;
 * MENU quits.
 */
public class TetherActivity extends Activity implements SurfaceHolder.Callback, Server.Control, Jobs.Shooter {
    static final String VERSION = "0.15.3";

    private final Handler main = new Handler();
    private SurfaceHolder holder;
    private TextView helpView, logView;
    private Hud hud;
    private Controls controls;
    private String shownNotice = "";
    private static boolean paramsDumped;
    private Typeface font = Typeface.DEFAULT;
    private CameraEx cameraEx;
    private Camera camera;
    private WifiManager wifi;
    private Boolean wifiWasOff;
    private String ip, ssid;
    private final LiveView live = new LiveView();
    private Server server;
    private Beacon beacon;
    private String lastPhoto = "-";
    private int sentPhotos;

    private boolean remoteShot, shooting;
    private Jobs jobs;
    private CardWatch cardWatch;
    private OverlayView overlay;
    private final Screens screens = new Screens();
    private boolean inWifiSettings; // our own trip to the Wi-Fi settings: keep Wi-Fi on

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        Log.init(getFilesDir()); // internal storage: the app never writes to the memory card
        if (Log.free() >= 0 && Log.free() < 512 * 1024) Log.makeRoom();   // nearly full: the log and clean-up queue need room
        Thread.setDefaultUncaughtExceptionHandler(new Thread.UncaughtExceptionHandler() {
            public void uncaughtException(Thread th, Throwable t) { Log.e("UNCAUGHT in " + th.getName(), t); System.exit(1); }
        });
        try { font = Typeface.createFromAsset(getAssets(), "fonts/TetherKR-Regular.ttf"); } catch (Throwable t) {}
        FrameLayout root = new FrameLayout(this);
        SurfaceView sv = new SurfaceView(this);
        root.addView(sv, new FrameLayout.LayoutParams(-1, -1));
        overlay = new OverlayView(this);
        overlay.setGrid(getSharedPreferences("tether", 0).getBoolean("grid", false));
        root.addView(overlay, new FrameLayout.LayoutParams(-1, -1));

        hud = new Hud(this, font);
        hud.setMode(getSharedPreferences("tether", 0).getInt("disp", Hud.BASIC));
        root.addView(hud, new FrameLayout.LayoutParams(-1, -1));

        helpView = label(17, Color.WHITE);
        helpView.setBackgroundColor(0xd0000000);
        helpView.setPadding(28, 20, 28, 20);
        helpView.setGravity(Gravity.CENTER);
        root.addView(helpView, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));

        logView = label(11, Color.WHITE);
        logView.setBackgroundColor(0xe0000000);
        logView.setPadding(14, 10, 14, 10);
        logView.setGravity(Gravity.BOTTOM);
        logView.setVisibility(View.GONE);
        root.addView(logView, new FrameLayout.LayoutParams(-1, -1));
        setContentView(root);
        holder = sv.getHolder();
        holder.setType(SurfaceHolder.SURFACE_TYPE_PUSH_BUFFERS);
        wifi = (WifiManager) getSystemService(Context.WIFI_SERVICE);
        jobs = new Jobs(main, this);
        controls = new Controls(controlsHost, main);
        screens.setWake(new Runnable() { public void run() {
            if (camera == null) return;
            try { camera.autoFocus(new Camera.AutoFocusCallback() { public void onAutoFocus(boolean ok, Camera c) {
                try { c.cancelAutoFocus(); } catch (Throwable t) {}                // a wake, not a focus lock
            } }); } catch (Throwable t) { Log.e("finder wake", t); }
        } });
        screens.setOnChange(new Runnable() { public void run() { main.post(new Runnable() { public void run() { hud.setFinder(screens.finder()); } }); } });
        Log.setSink(new Log.Sink() { public void onLine() { main.post(refresh); } });
        Log.i("=== Tether Cam " + VERSION + " on " + model() + " (lifecycle: create) " + Log.health());
    }

    private TextView label(int size, int color) {
        TextView t = new TextView(this);
        t.setTextSize(size);
        t.setTextScaleX(Hud.SCALE_X);                               // the wide panel stretches the 4:3 frame
        t.setTextColor(color);
        t.setTypeface(font);
        t.setShadowLayer(2, 0, 1, 0xff000000);
        return t;
    }

    private static String model;

    /** the camera's own model name ("ILCE-6500"); android.os.Build.MODEL only says "ScalarA", the platform */
    static String model() {
        if (model != null) return model;
        String m = null;
        try { m = ScalarProperties.getString(ScalarProperties.PROP_MODEL_NAME); } catch (Throwable t) {}
        if (m == null || m.trim().length() == 0) try { m = ScalarProperties.getString(ScalarProperties.PROP_UI_MODEL_NAME); } catch (Throwable t) {}
        if (m == null || m.trim().length() == 0) m = android.os.Build.MODEL;
        return model = m.trim();
    }

    // ------------------------------------------------------------ lifecycle
    @Override
    protected void onResume() {
        super.onResume();
        Log.i("lifecycle: resume");
        resumed = true;
        screens.open();
        inWifiSettings = false;
        CardCleaner.count();                                   // left from a power-off: the idle clean-up takes them
        lastActivity = System.currentTimeMillis();
        openCamera();
        holder.addCallback(this);
        controls.load();
        if (!paramsDumped && cameraEx != null) { paramsDumped = true; NativeInfo.dumpParameters(cameraEx); }
        cardWatch = new CardWatch(this);
        cardWatch.start();
        setAutoPowerOff(false);
        try {
            if (wifiWasOff == null) wifiWasOff = wifi.getWifiState() != WifiManager.WIFI_STATE_ENABLED;
            wifi.setWifiEnabled(true);
        } catch (Throwable t) { Log.e("wifi", t); }
        server = new Server(live, this);
        server.start();
        beacon = new Beacon();
        beacon.start();
        live.setPaused(false);
        main.post(wifiPoll);
        main.postDelayed(postExposure, 500);
    }

    @Override
    protected void onPause() {
        super.onPause();
        // Power-off arrives here too, and the camera keeps its screen on until this returns: nothing here may wait.
        // Each step is timed, so a slow power-off shows which one held it.
        long t0 = System.currentTimeMillis();
        Log.i("lifecycle: pausing");
        StringBuilder took = new StringBuilder();
        getSharedPreferences("tether", 0).edit().putInt("disp", hud.mode()).commit();
        resumed = false;
        long t = step(took, "prefs", t0);
        screens.close();
        t = step(took, "screens", t);
        jobs.stop();
        main.removeCallbacks(wifiPoll);
        live.setPaused(true);
        t = step(took, "jobs", t);
        if (server != null) server.stop();
        if (beacon != null) beacon.stop();
        t = step(took, "server", t);
        setAutoPowerOff(true);
        holder.removeCallback(this);
        main.removeCallbacks(storeWatchdog);
        if (cardWatch != null) cardWatch.stop();
        t = step(took, "watch", t);
        closeCamera();
        t = step(took, "camera", t);
        // The card clean-up is not waited for any more: it held the screen on at power-off for up to 6 s. The queue
        // stays in CLEAN.TXT; the idle clean-up of the next session runs it.
        ip = null;
        // leave the radio as we found it whenever the app leaves the screen (power switch included), not only on exit
        if (!inWifiSettings) try { if (Boolean.TRUE.equals(wifiWasOff)) wifi.setWifiEnabled(false); } catch (Throwable e) {}
        step(took, "wifi", t);
        Log.i("lifecycle: pause steps " + took + " total " + (System.currentTimeMillis() - t0) + " ms, " + CardCleaner.count() + " deletions left queued");
        Log.i("lifecycle: pause" + (inWifiSettings ? " (Wi-Fi settings)" : ", Wi-Fi restored, auto power-off restored"));
    }

    @Override
    protected void onStop() {
        super.onStop();
        Log.i("lifecycle: stop");
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        Log.i("lifecycle: destroy");
        try { if (Boolean.TRUE.equals(wifiWasOff)) wifi.setWifiEnabled(false); } catch (Throwable t) {}
    }

    private void openCamera() {
        try {
            cameraEx = CameraEx.open(0, null);                // the preview option (as Sony's apps) did not bring the viewfinder
            camera = cameraEx.getNormalCamera();
        } catch (Throwable t) { Log.e("camera open", t); return; }
        applySilent();
        try {
            cameraEx.setStoreImageCompleteListener(new CameraEx.StoreImageCompleteListener() {
                public void onDone(int r, CameraEx.StoreImageInfo i, CameraEx c) { onStored(r, i); }
            });
            cameraEx.setShutterListener(new CameraEx.ShutterListener() {
                public void onShutter(int status, CameraEx c) {
                    if (remoteShot) { remoteShot = false; try { cameraEx.cancelTakePicture(); } catch (Throwable t) {} }
                }
            });
            cameraEx.setShutterSpeedChangeListener(new CameraEx.ShutterSpeedChangeListener() {
                public void onShutterSpeedChange(final CameraEx.ShutterSpeedInfo i, CameraEx c) {
                    Exposure.shutterInfo = i;
                    main.post(new Runnable() { public void run() {
                        hud.quick("shutter", Exposure.shutter(new android.util.Pair<Integer, Integer>(i.currentShutterSpeed_n, i.currentShutterSpeed_d)));
                    } });
                    exposureChanged();
                }
            });
            cameraEx.setApertureChangeListener(new CameraEx.ApertureChangeListener() {
                public void onApertureChange(final CameraEx.ApertureInfo i, CameraEx c) {
                    Exposure.apertureInfo = i;
                    main.post(new Runnable() { public void run() { hud.quick("aperture", Exposure.aperture(i.currentAperture)); } });
                    exposureChanged();
                }
            });
        } catch (Throwable t) { Log.e("listeners", t); }
    }

    /** onPause timing: "name ms" when a step took a while */
    private static long step(StringBuilder took, String name, long since) {
        long now = System.currentTimeMillis();
        if (now - since >= 30) took.append(name).append(' ').append(now - since).append("ms ");
        return now;
    }

    private void closeCamera() {
        try { if (camera != null) camera.stopPreview(); } catch (Throwable t) {}
        try { if (cameraEx != null) cameraEx.release(); } catch (Throwable t) {}
        cameraEx = null;
        camera = null;
    }

    /**
     * The camera can stop calling back after a picture (seen once on the a6500 after its clock jumped: the files landed on
     * the card, no store callback came). Release and open it again, which re-registers every listener.
     */
    private void reopenCamera(String why) {
        if (reopening) return;
        reopening = true;
        Log.i("camera: reopening (" + why + ")");
        live.setPaused(true);
        closeCamera();
        // the camera opens again only once the clean-up is through: open, it would hold the image database up and the
        // camera would stop reporting stored pictures. The screen stays live meanwhile (a few seconds at most).
        final Thread clean = CardCleaner.start(getContentResolver());
        final long t0 = System.currentTimeMillis();
        main.post(new Runnable() {
            public void run() {
                if (clean != null && clean.isAlive() && System.currentTimeMillis() - t0 < 20000) { main.postDelayed(this, 150); return; }
                reopening = false;
                if (!resumed) return;                              // the app left the screen meanwhile
                openCamera();
                try { if (camera != null && holder.getSurface() != null && holder.getSurface().isValid()) { camera.setPreviewDisplay(holder); camera.startPreview(); } }
                catch (Throwable t) { Log.e("preview after reopen", t); }
                live.setPaused(false);
                main.postDelayed(postExposure, 500);
            }
        });
    }

    private boolean reopening, resumed;

    /** the last key press or shutter: card clean-up waits for a quiet moment */
    private long lastActivity;

    /**
     * Deletions the phone asked for run only with the camera closed (see CardCleaner). Instead of waiting for the app
     * to close, close and reopen the camera for a moment once nothing has happened for a while: ~1 s of live view lost.
     */
    private void idleClean() {
        if ((CardCleaner.pending <= 0 && !CardCleaner.dbDirty) || CardCleaner.stuck() || reopening || shooting || shutterAt != 0 || (jobs != null && jobs.busy()) || cameraEx == null) return;
        long now = System.currentTimeMillis();
        boolean urgent = CardCleaner.urgent;                   // the user deleted shots in the app: soon, not after 15 s
        if (now - lastActivity < (urgent ? 3000 : 15000) || now - CardCleaner.lastQueued < (urgent ? 1500 : 5000)) return;
        reopenCamera("card clean-up, " + CardCleaner.pending + " waiting");
    }

    /** set when a picture is taken; cleared by the store callback */
    private long shutterAt;
    private final Runnable storeWatchdog = new Runnable() {
        public void run() {
            if (shutterAt == 0) return;
            long ago = System.currentTimeMillis() - shutterAt;
            shutterAt = 0;
            Log.i("store: no callback " + ago + " ms after the shutter");
            if (cardWatch != null) cardWatch.scanNow();
            reopenCamera("no store callback");
        }
    };

    private void armStoreWatchdog() {
        shutterAt = System.currentTimeMillis();
        lastActivity = shutterAt;
        main.removeCallbacks(storeWatchdog);
        main.postDelayed(storeWatchdog, 8000);
    }

    public void surfaceCreated(SurfaceHolder h) {
        try { camera.setPreviewDisplay(h); camera.startPreview(); } catch (Throwable t) { Log.e("preview", t); }
    }
    public void surfaceChanged(SurfaceHolder h, int f, int w, int hh) {}
    public void surfaceDestroyed(SurfaceHolder h) {}

    private void setAutoPowerOff(boolean on) {
        Intent i = new Intent("com.android.server.DAConnectionManagerService.apo");
        i.putExtra("apo_info", on ? "APO/NORMAL" : "APO/NO");
        sendBroadcast(i);
    }

    // ------------------------------------------------------------ Wi-Fi + status
    private long lastWall, lastUp;
    private final Runnable wifiPoll = new Runnable() {
        public void run() {
            try {
                WifiInfo w = wifi.getConnectionInfo();
                int a = w == null ? 0 : w.getIpAddress();
                String now = a == 0 ? null : Formatter.formatIpAddress(a);
                if (now == null ? ip != null : !now.equals(ip)) {
                    ip = now;
                    ssid = now == null ? null : w.getSSID();
                    Log.i(now == null ? "wifi: not connected" : "wifi: " + ssid + " " + ip);
                }
                beacon.announce(ip == null ? null : "SONYTETHER 1 " + ip + " " + Server.PORT + " " + model());
            } catch (Throwable t) { Log.e("wifi poll", t); }
            long wall = System.currentTimeMillis(), up = android.os.SystemClock.elapsedRealtime();
            if (lastWall != 0) {
                long dw = wall - lastWall, du = up - lastUp;
                if (Math.abs(dw - du) > 5000 || du > 10000) Log.i("clock: wall moved " + dw + " ms, uptime " + du + " ms");
            }
            lastWall = wall; lastUp = up;
            idleClean();
            // not while the dials are moving: the read takes the camera for a moment
            if (cameraEx != null && !reopening && System.currentTimeMillis() - lastChange > 1500) hud.setInfo(NativeInfo.read(TetherActivity.this, cameraEx));
            refresh.run();
            main.postDelayed(this, 1000);
        }
    };

    private final Runnable refresh = new Runnable() {
        public void run() {
            int phones = server == null ? 0 : server.eventClients();
            // Tether's own state stays one small line; the rest of the screen is the camera's
            String line = ip == null ? "\u25cb " + Ko.WIFI_CONNECTING
                : phones > 0 ? "\u25cf " + Ko.PHONE_CONNECTED + (sentPhotos > 0 ? "  " + sentPhotos : "")
                : "\u25cf " + Ko.PHONE_WAITING;
            hud.setLink(line, ip == null ? 0xffffc060 : phones > 0 ? 0xff80ff9a : 0xffdddddd);
            helpView.setText(Ko.WIFI_HELP_TITLE + "\n\n" + Ko.WIFI_HELP_BODY);
            helpView.setVisibility(ip == null && logView.getVisibility() != View.VISIBLE ? View.VISIBLE : View.GONE);
            String n = Log.lastNotice();
            if (n != null && !n.equals(shownNotice)) { shownNotice = n; hud.notice(n); }
            if (logView.getVisibility() == View.VISIBLE) logView.setText(Ko.LOG_TITLE + "\n\n" + Log.tail(18));
        }
    };

    /** the camera reports SSIDs in quotes */
    private static String clean(String ssid) {
        if (ssid == null) return "";
        return ssid.length() > 1 && ssid.startsWith("\"") && ssid.endsWith("\"") ? ssid.substring(1, ssid.length() - 1) : ssid;
    }

    public String infoJson() {
        return "{\"model\":" + Events.q(model()) + ",\"app\":" + Events.q(VERSION)
            + ",\"ip\":" + Events.q(String.valueOf(ip)) + ",\"ssid\":" + Events.q(String.valueOf(ssid))
            + ",\"live\":" + live.viewers() + "}";
    }

    // ------------------------------------------------------------ exposure
    /** from the phone (HTTP thread): runs on the main thread and waits for the result */
    public String exposure(final String op) {
        final String[] out = { "{\"error\":\"camera busy\"}" };
        final CountDownLatch done = new CountDownLatch(1);
        main.post(new Runnable() {
            public void run() {
                try { if (cameraEx != null) out[0] = Exposure.apply(cameraEx, op); }
                finally { done.countDown(); }
                if (op != null) { exposureChanged(); Log.notice(String.format(Ko.EXPOSURE_CHANGED, op)); }
            }
        });
        try { done.await(3, TimeUnit.SECONDS); } catch (InterruptedException e) {}
        return out[0];
    }

    /**
     * dial turned on the camera, or a step from the phone landed. The camera screen has already shown the new value
     * (Hud.quick); the full read and the phone follow once the turning pauses, in one go.
     */
    private void exposureChanged() {
        lastChange = System.currentTimeMillis();
        main.removeCallbacks(postExposure);
        main.postDelayed(postExposure, 400);
    }

    private long lastChange;

    private final Runnable postExposure = new Runnable() {
        public void run() {
            if (cameraEx == null) return;
            String st = Exposure.state(cameraEx);
            hud.setInfo(NativeInfo.read(TetherActivity.this, cameraEx));
            refresh.run();
            Events.post(st);
            if (settingsDirty) {                                // the Fn settings, after one changed (camera or phone):
                settingsDirty = false;                          // reading them all takes the camera for a moment,
                String set = settingsJson();                    // so not after every exposure notch
                if (!set.equals(lastSettings)) { lastSettings = set; Events.post(set); }
            }
        }
    };

    // ------------------------------------------------------------ shooting
    /** from the phone: autofocus, then shoot one frame */
    public void shutter() {
        main.post(new Runnable() {
            public void run() {
                if (jobs.busy()) jobs.stop();
                if (shoot(true)) Log.notice(Ko.REMOTE_SHUTTER);
            }
        });
    }

    public CameraEx camera() { return cameraEx; }

    public android.content.ContentResolver resolver() { return getContentResolver(); }

    /** autofocus (optional), then one picture. Main thread. False when the camera is still busy with the last one. */
    public boolean shoot(boolean af) {
        if (camera == null || shooting) return false;
        shooting = true;
        final boolean[] fired = { false };
        final Runnable fire = new Runnable() {
            public void run() {
                if (fired[0]) return;
                fired[0] = true;
                remoteShot = true;
                armStoreWatchdog();
                try { cameraEx.burstableTakePicture(); } catch (Throwable t) { Log.e("takePicture", t); shooting = false; }
                main.postDelayed(new Runnable() {             // never leave the shutter held
                    public void run() {
                        if (remoteShot) { remoteShot = false; try { cameraEx.cancelTakePicture(); } catch (Throwable t) {} }
                        shooting = false;
                    }
                }, 4000);
            }
        };
        if (af) {
            focusWithFeedback(fire);
            main.postDelayed(fire, 1500);                         // manual focus never calls back
        } else main.post(fire);
        return true;
    }

    /** /timer /interval /bracket /stop /focus /mf from the phone, run on the main thread */
    public String command(final String path, final java.util.Map<String, String> q) {
        final String[] out = { "{\"error\":\"camera busy\"}" };
        final CountDownLatch done = new CountDownLatch(1);
        main.post(new Runnable() {
            public void run() {
                try {
                    if (cameraEx == null) return;
                    if (path.equals("/timer")) { jobs.timer(num(q, "s", 2)); out[0] = jobs.state(); }
                    else if (path.equals("/interval")) { jobs.interval(num(q, "count", 10), num(q, "sec", 5)); out[0] = jobs.state(); }
                    else if (path.equals("/bracket")) { jobs.bracket(num(q, "count", 3), num(q, "step", 3)); out[0] = jobs.state(); }
                    else if (path.equals("/stop")) { jobs.stop(); out[0] = jobs.state(); }
                    else if (path.equals("/job")) out[0] = jobs.state();
                    else if (path.equals("/focus")) {
                        overlay.setFocusPoint(flt(q, "x"), flt(q, "y"));
                        out[0] = Focus.touch(cameraEx, flt(q, "x"), flt(q, "y"));
                        focusWithFeedback(null);
                    }
                    else if (path.equals("/mf")) out[0] = Focus.drive(cameraEx, num(q, "d", 1));
                    else if (path.equals("/settings")) out[0] = settingsJson();
                    else if (path.equals("/setting")) {
                        String kind = String.valueOf(q.get("kind")), value = String.valueOf(q.get("value"));
                        boolean ok;
                        if (kind.equals("silent")) {
                            ok = true;
                            if (getSharedPreferences("tether", 0).getBoolean("silent", false) != value.equals("true")) controlsHost.toggleSilent();
                        } else ok = controls.setFromPhone(kind, value);
                        if (ok) { settingsDirty = true; exposureChanged(); }
                        String st = settingsJson();
                        out[0] = ok ? st : st.substring(0, st.length() - 1) + ",\"error\":" + Events.q("바꿀 수 없어요: " + kind + " " + value) + "}";
                    }
                } catch (Throwable t) {
                    Log.e("command " + path, t);
                    out[0] = "{\"error\":" + Events.q(String.valueOf(t)) + "}";
                } finally { done.countDown(); }
            }
        });
        try { done.await(3, TimeUnit.SECONDS); } catch (InterruptedException e) {}
        return out[0];
    }

    private String settingsJson() {
        return controls.settingsJson(getSharedPreferences("tether", 0).getBoolean("silent", false));
    }

    private String lastSettings;
    private boolean settingsDirty = true;

    private static int num(java.util.Map<String, String> q, String k, int dflt) {
        try { return Integer.parseInt(q.get(k)); } catch (Throwable t) { return dflt; }
    }

    private static float flt(java.util.Map<String, String> q, String k) {
        try { return Float.parseFloat(q.get(k)); } catch (Throwable t) { return 0.5f; }
    }

    private void onStored(final int result, final CameraEx.StoreImageInfo info) {
        shooting = false;
        shutterAt = 0;
        main.removeCallbacks(storeWatchdog);
        main.post(new Runnable() { public void run() { jobs.onStored(); } });
        new Thread(new Runnable() {
            public void run() {
                String dir = (info.DirectoryName == null ? "" : info.DirectoryName).replaceAll("/+", "/");
                if (!dir.endsWith("/")) dir += "/";
                File root = Environment.getExternalStorageDirectory();
                boolean found = false;
                for (int k = 0; k < 20 && !found; k++) {
                    found = new File(root, dir + info.FileName + ".JPG").isFile() || new File(root, dir + info.FileName + ".ARW").isFile();
                    if (!found) try { Thread.sleep(100); } catch (InterruptedException e) {}
                }
                Log.i("stored r=" + result + " " + dir + info.FileName + " found=" + found);
                if (found) announce(dir, info.FileName, "store");
            }
        }, "stored").start();
    }

    private final java.util.Set<String> announced = new java.util.HashSet<String>();

    /** tell the phone about a new shot, once — from the store callback or, when that never came, from the card watcher */
    void announce(String dir, String name, String via) {
        synchronized (announced) { if (!announced.add(name)) return; }
        if (cardWatch != null) cardWatch.known(name);
        File root = Environment.getExternalStorageDirectory();
        File j = new File(root, dir + name + ".JPG"), a = new File(root, dir + name + ".ARW");
        String jpg = j.isFile() ? dir + j.getName() : null, raw = a.isFile() ? dir + a.getName() : null;
        long jpgSize = jpg == null ? 0 : j.length(), rawSize = raw == null ? 0 : a.length();
        if (jpg == null && raw == null) return;
        if (!via.equals("store")) Log.i("watch: " + dir + name + " found on the card without a store callback");
        lastPhoto = name;
        sentPhotos++;
        Log.notice(String.format(Ko.SHOT, name));
        String src = jpg != null ? jpg : raw;
        String preview = Previews.get(src) != null ? src : null;     // ready before the phone asks
        Events.post("{\"type\":\"photo\",\"name\":" + Events.q(name)
            + ",\"preview\":" + (preview == null ? "null" : Events.q(preview))
            + ",\"jpg\":" + (jpg == null ? "null" : Events.q(jpg)) + ",\"jpgSize\":" + jpgSize
            + ",\"raw\":" + (raw == null ? "null" : Events.q(raw)) + ",\"rawSize\":" + rawSize
            + ",\"rot\":" + (jpg == null ? 1 : Previews.orientation(j))
            + ",\"t\":" + System.currentTimeMillis() + "}");
    }

    /** a shot the watcher found: the store callback is lost, so free the shutter and recover the camera */
    void watchFound() {
        main.post(new Runnable() {
            public void run() {
                shooting = false;
                jobs.onStored();
                if (shutterAt != 0) { shutterAt = 0; main.removeCallbacks(storeWatchdog); reopenCamera("store callback missing"); }
            }
        });
    }

    // ------------------------------------------------------------ touch: the focus point (focus only, no shutter)
    @Override
    public boolean onTouchEvent(android.view.MotionEvent ev) {
        if (ev.getAction() != android.view.MotionEvent.ACTION_UP || cameraEx == null) return true;
        int w = overlay.getWidth(), h = overlay.getHeight();
        if (w <= 0 || h <= 0) return true;
        float x = Math.max(0, Math.min(1, ev.getX() / w)), y = Math.max(0, Math.min(1, ev.getY() / h));
        lastActivity = System.currentTimeMillis();
        overlay.setFocusPoint(x, y);
        Log.i("touch: focus point " + x + "," + y);
        Focus.touch(cameraEx, x, y);
        overlay.setAf(OverlayView.AF_BUSY);                      // the frame shows where it went; half-press focuses there
        main.removeCallbacks(hideAf);
        main.postDelayed(hideAf, 1200);
        return true;
    }

    // ------------------------------------------------------------ keys
    /**
     * Every key comes here first, before any view, and every key is consumed: a key passed on to the system — the mode
     * dial above all — makes the firmware close the app (Recipe Lab does the same).
     */
    @Override
    public boolean dispatchKeyEvent(KeyEvent e) {
        lastActivity = System.currentTimeMillis();
        int sc = e.getScanCode();
        // the eye sensor goes to the camera, which moves the picture to the viewfinder by itself (as Sony's own apps
        // leave it); taking it here kept the viewfinder dark
        if (sc == Screens.EYE_SENSOR) {
            if (e.getRepeatCount() == 0) Log.i("eye " + (e.getAction() == KeyEvent.ACTION_DOWN ? "near" : "away") + ", display " + screens.active());
            return super.dispatchKeyEvent(e);
        }
        if (e.getAction() == KeyEvent.ACTION_DOWN) {
            if (e.getRepeatCount() == 0) Log.i("key down " + sc);
            onKeyDown(e.getKeyCode(), e);
        } else if (e.getAction() == KeyEvent.ACTION_UP) onKeyUp(e.getKeyCode(), e);
        return true;
    }

    @Override
    public boolean onKeyDown(int keyCode, KeyEvent e) {
        int sc = e.getScanCode();
        switch (sc) {                                                  // dials: every notch counts, repeats too
            case ScalarInput.ISV_DIAL_1_CLOCKWISE: if (!controls.dial(1)) dial(true, 1); return true;
            case ScalarInput.ISV_DIAL_1_COUNTERCW: if (!controls.dial(-1)) dial(true, -1); return true;
            case ScalarInput.ISV_DIAL_KURU_CLOCKWISE: case ScalarInput.ISV_DIAL_2_CLOCKWISE: case ScalarInput.ISV_DIAL_3_CLOCKWISE:
                if (!controls.dial(1)) dial(false, 1); return true;
            case ScalarInput.ISV_DIAL_KURU_COUNTERCW: case ScalarInput.ISV_DIAL_2_COUNTERCW: case ScalarInput.ISV_DIAL_3_COUNTERCW:
                if (!controls.dial(-1)) dial(false, -1); return true;
        }
        if (e.getRepeatCount() > 0) return true;
        // the log covers the screen: any button closes it (▼ is a custom key, so it opened a strip behind the log)
        if (logView.getVisibility() == View.VISIBLE && sc != ScalarInput.ISV_KEY_S2 && sc != ScalarInput.ISV_KEY_MODE_DIAL) {
            controlsHost.toggleLog();
            return true;
        }
        switch (sc) {
            case ScalarInput.ISV_KEY_S1_1:
                if (controls.popupOpen()) { controls.keyDown(sc); return true; }   // half-press closes a strip, as on the camera
                focusWithFeedback(null);
                return true;
            case ScalarInput.ISV_KEY_S2:
                if (afStarted != 0) {                             // still focusing: shoot when it lands, don't restart it
                    shootAfterAf = true;
                    return true;
                }
                takeNow();
                return true;
            case ScalarInput.ISV_KEY_MODE_DIAL:
                main.postDelayed(new Runnable() { public void run() { exposureChanged(); } }, 300);   // the new mode
                return true;
        }
        if (controls.enterOnFn(sc)) return true;                  // Fn strip: the centre button runs the item
        if (controls.keyDown(sc)) return true;                    // DISP and the camera's custom keys
        if (sc == ScalarInput.ISV_KEY_MENU || sc == ScalarInput.ISV_KEY_SK1) {
            if (logView.getVisibility() == View.VISIBLE) controlsHost.toggleLog();
            else finish();
        }
        return true;
    }

    @Override
    public boolean onKeyUp(int keyCode, KeyEvent e) {
        switch (e.getScanCode()) {
            case ScalarInput.ISV_KEY_S1_1:
                if (shootAfterAf) return true;                    // full press waiting on focus: let it finish
                afStarted = 0;
                try { camera.cancelAutoFocus(); } catch (Throwable t) {}
                main.postDelayed(hideAf, 600);
                return true;
            case ScalarInput.ISV_KEY_S2:
                try { cameraEx.cancelTakePicture(); } catch (Throwable t) {}
                return true;
        }
        controls.keyUp(e.getScanCode());
        return true;
    }

    private final Controls.Host controlsHost = new Controls.Host() {
        public CameraEx camera() { return cameraEx; }
        public Hud hud() { return hud; }
        public void changed() { settingsDirty = true; exposureChanged(); }
        public void autofocus() { focusWithFeedback(null); }
        public void scanSettings() { SettingScan.run(TetherActivity.this); }
        public void toggleFinder() { screens.toggleFinder(); }
        public void toggleSilent() {
            boolean on = !getSharedPreferences("tether", 0).getBoolean("silent", false);
            getSharedPreferences("tether", 0).edit().putBoolean("silent", on).commit();
            applySilent();
            Log.notice(on ? Ko.SILENT_ON : Ko.SILENT_OFF);
            settingsDirty = true;
            exposureChanged();
        }
        public void toggleGrid() {
            overlay.setGrid(!overlay.grid());
            getSharedPreferences("tether", 0).edit().putBoolean("grid", overlay.grid()).commit();
            Log.notice(overlay.grid() ? Ko.GRID_ON : Ko.GRID_OFF);
        }
        public void toggleLog() {
            logView.setVisibility(logView.getVisibility() == View.VISIBLE ? View.GONE : View.VISIBLE);
            refresh.run();
        }
        public void openWifiSettings() { TetherActivity.this.openWifiSettings(); }
        public void exit() { finish(); }
    };

    /**
     * Silent shooting (the electronic shutter, "silent-shutter-mode"). An app gets the camera with its own settings,
     * so the camera menu's Silent Shooting does not carry over: the app keeps its own choice and sets it on open.
     */
    private void applySilent() {
        if (camera == null) return;
        boolean on = getSharedPreferences("tether", 0).getBoolean("silent", false);
        try {
            Camera.Parameters p = camera.getParameters();
            p.set("silent-shutter-mode", on ? "true" : "false");
            camera.setParameters(p);
            Log.i("silent: " + on + ", camera now " + camera.getParameters().get("silent-shutter-mode"));
        } catch (Throwable t) { Log.e("silent", t); }
    }

    /**
     * A dial notch, as the a6500 is set up (wheel = aperture, top dial = shutter, Ev comp on the top dial):
     * M: top = shutter, wheel = aperture. A: top = compensation, wheel = aperture. S: top = compensation, wheel =
     * shutter. P: top = compensation, wheel = program shift. The mode comes from the screen's info, so a notch never
     * waits on a camera read; compensation is shown at once and set once the notches pause.
     */
    private void dial(boolean top, int dir) {
        if (cameraEx == null) return;
        String mode = hud.info().mode;
        try {
            if (mode.equals("M")) Exposure.step(cameraEx, top ? (dir > 0 ? "ss+" : "ss-") : (dir > 0 ? "ap+" : "ap-"));
            else if (!top && mode.equals("A")) Exposure.step(cameraEx, dir > 0 ? "ap+" : "ap-");
            else if (!top && mode.equals("S")) Exposure.step(cameraEx, dir > 0 ? "ss+" : "ss-");
            else if (!top && mode.equals("P")) cameraEx.adjustProgramLine(dir);
            else evNotch(dir);
        } catch (Throwable t) { Log.e("dial", t); }
        exposureChanged();
    }

    private int evTarget = Integer.MIN_VALUE, evMin, evMax;
    private float evStep;

    private void evNotch(int dir) {
        if (evTarget == Integer.MIN_VALUE) {
            Camera.Parameters p = camera.getParameters();
            evTarget = p.getExposureCompensation();
            evMin = p.getMinExposureCompensation();
            evMax = p.getMaxExposureCompensation();
            evStep = p.getExposureCompensationStep();
        }
        evTarget = Math.max(evMin, Math.min(evMax, evTarget + (dir > 0 ? 1 : -1)));
        hud.quick("ev", Glyphs.ev(evTarget * evStep));
        main.removeCallbacks(applyEv);
        main.postDelayed(applyEv, 60);
    }

    private final Runnable applyEv = new Runnable() {
        public void run() {
            if (camera == null || evTarget == Integer.MIN_VALUE) return;
            try {
                Camera.Parameters p = camera.getParameters();
                p.setExposureCompensation(evTarget);
                camera.setParameters(p);
            } catch (Throwable t) { Log.e("ev", t); }
            evTarget = Integer.MIN_VALUE;          // next time start from the camera (the phone may have changed it)
        }
    };

    private void isoStep(int dir) {
        if (cameraEx == null) return;
        Exposure.isoStep(cameraEx, dir);
        exposureChanged();
    }

    private final Runnable hideAf = new Runnable() { public void run() { overlay.setAf(OverlayView.AF_NONE); } };

    /** autofocus with the focus box drawn: white while focusing, then green or red; {@code then} runs after */
    private void focusWithFeedback(final Runnable then) {
        if (camera == null) return;
        main.removeCallbacks(hideAf);
        overlay.setAf(OverlayView.AF_BUSY);
        final long t0 = System.currentTimeMillis();
        afStarted = t0;
        try {
            camera.autoFocus(new Camera.AutoFocusCallback() {
                public void onAutoFocus(final boolean ok, Camera c) {
                    final long ms = System.currentTimeMillis() - t0;
                    main.post(new Runnable() {
                        public void run() {
                            Log.i("af: " + (ok ? "locked" : "failed") + " in " + ms + " ms");
                            afStarted = 0;
                            if (shootAfterAf) { shootAfterAf = false; takeNow(); }
                            overlay.setAf(ok ? OverlayView.AF_OK : OverlayView.AF_FAIL);
                            main.removeCallbacks(hideAf);
                            main.postDelayed(hideAf, 1500);
                            if (then != null) then.run();
                        }
                    });
                }
            });
        } catch (Throwable t) { Log.e("autoFocus", t); overlay.setAf(OverlayView.AF_NONE); afStarted = 0; }
    }

    /** S2 pressed: the picture, with the store watchdog armed */
    private void takeNow() {
        if (camera == null) return;
        armStoreWatchdog();
        try { camera.takePicture(null, null, null); } catch (Throwable t) { Log.e("takePicture", t); }
    }

    private long afStarted;       // half-press focusing since (0: not focusing)
    private boolean shootAfterAf; // full press came during focusing

    private void openWifiSettings() {
        inWifiSettings = true;
        try { startActivity(new Intent("com.sony.scalar.app.wifisettings.WifiSettings")); return; } catch (Throwable t) {}
        try {
            Intent i = new Intent();
            i.setClassName("com.sony.scalar.app.wifisettings", "com.sony.scalar.app.wifisettings.WifiSettingsActivity");
            startActivity(i);
            return;
        } catch (Throwable t) {}
        try { startActivity(new Intent(android.provider.Settings.ACTION_WIFI_SETTINGS)); } catch (Throwable t) { Log.e("wifi settings", t); }
    }
}
