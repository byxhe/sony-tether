package com.sonytether.cam;

import android.hardware.Camera;

import com.sony.scalar.hardware.CameraEx;
import com.sony.scalar.sysutil.ScalarInput;
import com.sony.scalar.sysutil.didep.Settings;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * The camera's buttons, as the camera itself would use them. Each custom button's function is read from the camera's
 * own "Custom Key" settings (Settings.getKeyFunction, the way Sony's apps read them); where the camera gives nothing
 * this app knows, the a6500 owner's settings are the fallback. Settings open a strip at the bottom like the camera's:
 * the dials, the wheel or ◀▶ move it, the centre button or the same key closes it. A move shows at once; the camera
 * is set a moment later, once for a quick run of notches, so turning never waits on the camera. Main thread only.
 */
final class Controls {
    interface Host {
        CameraEx camera();
        Hud hud();
        void changed();                 // a setting moved: refresh the screen and tell the phone
        void autofocus();               // centre button (Eye AF on this camera): focus now
        void toggleGrid();
        void toggleSilent();
        void scanSettings();
        void toggleFinder();            // viewfinder ↔ monitor            // read-only settings-store scan (finding FINDER/MONITOR)            // silent shooting (electronic shutter), remembered by the app
        void toggleLog();
        void openWifiSettings();
        void exit();
    }

    // what Settings.getKeyFunction returns: the firmware's Settings.KeyFunction codes (read from the a6500's own
    // framework library) → what this app does with them. 0 (UNKNOWN) falls back to the owner's settings.
    private static final Map<Integer, String> FUNCTION = new HashMap<Integer, String>();
    static {
        int[] codes = { 0x5, 0x6, 0x8, 0xa, 0x4, 0x3, 0x7, 0xd, 0xe, 0xf, 0x10, 0xb, 0x12, 0x11, 0x2f,
            0x14, 0x15, 0x19, 0x1a, 0x1, 0x54, 0x2a, 0x5c, 0x5d, 0x6b, 0x36, 0x3c, 0x72, 0x76, 0x2 };
        String[] names = { "FlashMode", "FocusMode", "FaceDetection", "IsoSensitivity", "DriveMode", "ExposureCompensation", "FocusArea",
            "WhiteBalance", "DroHdr", "CreativeStyle", "PictureEffect", "MeteringMode", "ImageQuality", "ImageSize", "ImageAspect",
            "AelHold", "AelToggle", "AfMfHold", "AfMfToggle", "DispChange", "EyeAF", "App", "App", "App", "App", "Fn", "FocusHold",
            "FinderMonitor", "Silent", "None" };
        for (int i = 0; i < codes.length; i++) FUNCTION.put(codes[i], names[i]);
    }

    private final Host host;
    private final Map<Integer, String> assigned = new HashMap<Integer, String>();   // scan code → function
    private Setting open;               // the setting strip on screen, or null
    private int openKey;                // the key that opened it (pressing it again closes)
    private boolean aeLocked, mfHeld;
    private String focusBeforeHold;
    private final android.os.Handler main;
    private final Runnable autoClose = new Runnable() { public void run() { close(); } };
    private List<String> openValues;    // the open strip's values, read once when it opens
    private int openIndex;
    private String pending;             // a value shown but not yet set on the camera
    private final Runnable apply = new Runnable() { public void run() { applyPending(); } };

    Controls(Host host, android.os.Handler main) {
        this.host = host;
        this.main = main;
    }

    /** read the camera's custom key assignments (and log them, so unknown codes can be learned) */
    void load() {
        assigned.clear();
        // this camera's buttons, with the owner's settings as the fallback
        int[] keys = { ScalarInput.ISV_KEY_LEFT, ScalarInput.ISV_KEY_RIGHT, ScalarInput.ISV_KEY_DOWN, ScalarInput.ISV_KEY_ENTER,
            ScalarInput.ISV_KEY_CUSTOM1, ScalarInput.ISV_KEY_CUSTOM2, ScalarInput.ISV_KEY_CUSTOM3, ScalarInput.ISV_KEY_CUSTOM,
            ScalarInput.ISV_KEY_AEL, ScalarInput.ISV_KEY_AF_MF_MODE, ScalarInput.ISV_KEY_FOCUS_HOLD, ScalarInput.ISV_KEY_FN };
        String[] fallback = { "DriveMode", "IsoSensitivity", "PictureEffect", "EyeAF",
            "App", "App", "MeteringMode", "MeteringMode",
            "AelHold", "AfMfHold", "FocusHold", "Fn" };
        int[] codes = null;
        try { codes = Settings.getKeyFunction(keys); } catch (Throwable t) { Log.e("key functions", t); }
        StringBuilder b = new StringBuilder("keys:");
        for (int i = 0; i < keys.length; i++) {
            int code = codes != null && i < codes.length ? codes[i] : -1;
            String f = FUNCTION.get(code);
            if (f == null) f = fallback[i];
            assigned.put(keys[i], f);
            b.append(' ').append(keys[i]).append('=').append(code).append('/').append(f);
        }
        Log.i(b.toString());
        // the owner's choice: in this app the button in the middle of the AF/MF–AEL lever switches viewfinder ↔
        // monitor, whichever side the lever is on (the eye sensor does not reach apps)
        for (int k : new int[] { ScalarInput.ISV_KEY_AEL, ScalarInput.ISV_KEY_AF_MF_MODE, ScalarInput.ISV_KEY_AEL_AFMF }) assigned.put(k, "FinderMonitor");
    }

    boolean popupOpen() { return open != null; }

    /** a key went down (no repeats). True when handled here. */
    boolean keyDown(int sc) {
        if (open != null) {
            // ◀▶ move in every strip (even the Drive / ISO ones they open); centre, MENU, half-press or the key close it
            if (sc == ScalarInput.ISV_KEY_LEFT) { move(-1); return true; }
            if (sc == ScalarInput.ISV_KEY_RIGHT) { move(1); return true; }
            if (sc == openKey || sc == ScalarInput.ISV_KEY_ENTER || sc == ScalarInput.ISV_KEY_MENU || sc == ScalarInput.ISV_KEY_S1_1) { close(); return true; }
        }
        if (sc == ScalarInput.ISV_KEY_UP || sc == ScalarInput.ISV_KEY_DISP) {         // DISP, as on the camera
            int m = host.hud().nextMode();
            Log.i("disp: mode " + m);
            return true;
        }
        String f = assigned.get(sc);
        if (f == null) return false;
        if (f.equals("Fn")) { openFn(sc); return true; }
        if (f.equals("EyeAF")) { host.autofocus(); return true; }
        if (f.equals("AelHold") || f.equals("AelToggle")) { setAeLock(f.equals("AelToggle") ? !aeLocked : true); return true; }
        if (f.equals("AfMfHold") || f.equals("AfMfToggle")) { setMf(f.equals("AfMfToggle") ? !mfHeld : true); return true; }
        if (f.equals("FinderMonitor")) { host.toggleFinder(); return true; }
        if (f.equals("Silent")) { host.toggleSilent(); return true; }
        if (f.equals("DispChange")) { Log.i("disp: mode " + host.hud().nextMode()); return true; }
        if (f.equals("None")) return true;
        if (f.equals("FocusHold") || f.equals("App")) return true;                    // lens button / another app: nothing here
        Setting s = setting(f);
        if (s != null) { show(s, sc); return true; }
        return false;
    }

    boolean keyUp(int sc) {
        String f = assigned.get(sc);
        if (f == null) return false;
        if (f.equals("AelHold")) { setAeLock(false); return true; }
        if (f.equals("AfMfHold")) { setMf(false); return true; }
        return false;
    }

    /** a dial notch while a strip is open moves the strip instead of the exposure */
    boolean dial(int dir) {
        if (open == null) return false;
        move(dir);
        return true;
    }

    // ------------------------------------------------------------ the strip
    private void show(Setting s, int key) {
        applyPending();
        List<String> values;
        String cur;
        try { values = s.values(); cur = s.current(); } catch (Throwable t) { Log.e("read " + s.title, t); return; }
        if (values == null || values.isEmpty()) { Log.notice(Glyphs.title(s.title) + ": —"); return; }
        open = s;
        openKey = key;
        openValues = values;
        openIndex = Math.max(0, values.indexOf(cur));
        host.hud().showPopup(s.title, values.toArray(new String[values.size()]), openIndex);
        touch();
    }

    private void move(int dir) {
        Setting s = open;
        if (s == null) return;
        int size = openValues.size();
        int next = s.title.equals("fn") ? ((openIndex + dir) % size + size) % size          // Fn wraps around both ways
            : Math.max(0, Math.min(size - 1, openIndex + dir));
        if (next != openIndex) {
            openIndex = next;
            if (!s.silent()) {
                pending = openValues.get(next);
                if (s.title.equals("iso")) host.hud().quick("iso", pending.equals("0") ? "AUTO" : pending);
                main.removeCallbacks(apply);
                main.postDelayed(apply, 80);
            }
        }
        host.hud().showPopup(s.title, openValues.toArray(new String[openValues.size()]), openIndex);
        touch();
    }

    /** the value last shown goes to the camera */
    private void applyPending() {
        main.removeCallbacks(apply);
        Setting s = open;
        String v = pending;
        pending = null;
        if (s == null || v == null) return;
        long t0 = System.currentTimeMillis();
        try { s.set(v); } catch (Throwable t) { Log.e("set " + s.title, t); }
        Log.i("set " + s.title + " " + v + " in " + (System.currentTimeMillis() - t0) + " ms");
        host.changed();
    }

    private void close() {
        applyPending();
        main.removeCallbacks(autoClose);
        open = null;
        host.hud().hidePopup();
    }

    private void touch() {
        main.removeCallbacks(autoClose);
        main.postDelayed(autoClose, 6000);
    }

    // ------------------------------------------------------------ Fn: this app's own items, then the usual settings
    private void openFn(int key) {
        final String[] items = { "뷰파인더", "초점 모드", "초점 영역", "조용한 촬영", "드라이브", "ISO", "측광", "WB", "DRO", "이펙트", "격자", "기록", "설정 스캔", "Wi-Fi", "종료" };
        open = new Setting("fn") {
            int at = 0;
            List<String> values() { List<String> l = new ArrayList<String>(); for (String s : items) l.add(s); return l; }
            String current() { return items[at]; }
            void set(String v) { for (int i = 0; i < items.length; i++) if (items[i].equals(v)) at = i; }
            boolean silent() { return true; }
        };
        openKey = key;
        openValues = java.util.Arrays.asList(items);
        openIndex = 0;
        host.hud().showPopup("fn", items, 0);
        touch();
    }

    /** Fn strip: the centre button runs the item under the cursor */
    boolean enterOnFn(int sc) {
        if (open == null || !"fn".equals(open.title) || sc != ScalarInput.ISV_KEY_ENTER) return false;
        String item = openValues.get(openIndex);
        close();
        if (item.equals("격자")) host.toggleGrid();
        else if (item.equals("조용한 촬영")) host.toggleSilent();
        else if (item.equals("설정 스캔")) host.scanSettings();
        else if (item.equals("뷰파인더")) host.toggleFinder();
        else if (item.equals("기록")) host.toggleLog();
        else if (item.equals("Wi-Fi")) host.openWifiSettings();
        else if (item.equals("종료")) host.exit();
        else {
            String f = item.equals("드라이브") ? "DriveMode" : item.equals("iso") ? "IsoSensitivity" : item.equals("측광") ? "MeteringMode"
                : item.equals("WB") ? "WhiteBalance" : item.equals("dro") ? "DroHdr" : item.equals("이펙트") ? "PictureEffect"
                : item.equals("초점 모드") ? "FocusMode" : "FocusArea";
            Setting s = setting(f);
            if (s != null) show(s, ScalarInput.ISV_KEY_FN);
        }
        return true;
    }

    // ------------------------------------------------------------ the phone: the same settings over HTTP
    /** the settings the phone shows, by kind (Glyphs), and the camera's function behind each */
    static final String[] KINDS = { "focus", "area", "metering", "drive", "wb", "dro", "effect" };
    private static final String[] KIND_FUNCTION = { "FocusMode", "FocusArea", "MeteringMode", "DriveMode", "WhiteBalance", "DroHdr", "PictureEffect" };

    /**
     * {"type":"settings","silent":b,"focus":{"value":"af-s","values":[…],"names":[…],"labels":[…]},…}: values are
     * the camera's, names the full Korean ones, labels the short ones (the phone draws metering / area / drive itself)
     */
    String settingsJson(boolean silent) {
        StringBuilder b = new StringBuilder("{\"type\":\"settings\",\"silent\":").append(silent);
        for (int k = 0; k < KINDS.length; k++) {
            Setting s = setting(KIND_FUNCTION[k]);
            if (s == null) continue;
            try {
                List<String> values = s.values();
                String cur = s.current();
                b.append(",\"").append(KINDS[k]).append("\":{\"title\":").append(Events.q(Glyphs.title(KINDS[k])))
                    .append(",\"value\":").append(Events.q(cur)).append(",\"values\":[");
                StringBuilder names = new StringBuilder(), labels = new StringBuilder();
                for (int i = 0; i < values.size(); i++) {
                    String v = values.get(i), sep = i > 0 ? "," : "";
                    b.append(sep).append(Events.q(v));
                    names.append(sep).append(Events.q(Glyphs.name(KINDS[k], v)));
                    labels.append(sep).append(Events.q(Glyphs.label(KINDS[k], v)));
                }
                b.append("],\"names\":[").append(names).append("],\"labels\":[").append(labels).append("]}");
            } catch (Throwable t) { Log.e("settings " + KINDS[k], t); }
        }
        return b.append('}').toString();
    }

    /** a setting from the phone; false when the kind or value is unknown */
    boolean setFromPhone(String kind, String value) {
        for (int k = 0; k < KINDS.length; k++) if (KINDS[k].equals(kind)) {
            Setting s = setting(KIND_FUNCTION[k]);
            if (s == null) return false;
            try {
                if (!s.values().contains(value)) return false;
                s.set(value);
                Log.i("phone set " + kind + " " + value);
                if (open != null && open.title.equals(kind)) close();       // the strip on the camera would be stale
                return true;
            } catch (Throwable t) { Log.e("phone set " + kind, t); return false; }
        }
        return false;
    }

    // ------------------------------------------------------------ AE lock / AF-MF hold
    private void setAeLock(boolean on) {
        CameraEx cx = host.camera();
        if (cx == null) return;
        try {
            Camera.Parameters p = cx.getNormalCamera().getParameters();
            CameraEx.ParametersModifier m = cx.createParametersModifier(p);
            String want = null;
            @SuppressWarnings("rawtypes") List l = m.getSupportedAutoExposureLocks();
            if (l != null) for (Object o : l) {
                String s = String.valueOf(o);
                if (on ? (s.contains("lock") && !s.contains("unlock")) : (s.contains("unlock") || s.equals("off"))) want = s;
            }
            if (want == null) { Log.i("ael: no value in " + l); return; }
            m.setAutoExposureLock(want);
            cx.getNormalCamera().setParameters(p);
            aeLocked = on;
            Log.i("ael: " + want);
            host.changed();
        } catch (Throwable t) { Log.e("ael", t); }
    }

    private void setMf(boolean on) {
        CameraEx cx = host.camera();
        if (cx == null || on == mfHeld) return;
        try {
            Camera.Parameters p = cx.getNormalCamera().getParameters();
            if (on) {
                List<String> modes = p.getSupportedFocusModes();
                String mf = null;
                if (modes != null) for (String s : modes) if (s.contains("manual")) mf = s;
                if (mf == null) { Log.i("af/mf: no manual mode in " + modes); return; }
                focusBeforeHold = p.getFocusMode();
                p.setFocusMode(mf);
            } else if (focusBeforeHold != null) p.setFocusMode(focusBeforeHold);
            cx.getNormalCamera().setParameters(p);
            mfHeld = on;
            host.changed();
        } catch (Throwable t) { Log.e("af/mf", t); }
    }

    // ------------------------------------------------------------ settings, by Sony function name
    abstract static class Setting {
        final String title;
        Setting(String title) { this.title = title; }
        abstract List<String> values();
        abstract String current();
        abstract void set(String v) throws Exception;
        boolean silent() { return false; }
    }

    private Setting setting(String f) {
        final CameraEx cx = host.camera();
        if (cx == null) return null;
        if (f.equals("IsoSensitivity")) return new ModSetting(cx, "ISO") {
            @SuppressWarnings("rawtypes") List raw() { return m().getSupportedISOSensitivities(); }
            String cur() { return String.valueOf(m().getISOSensitivity()); }
            void put(CameraEx.ParametersModifier m, String v) { m.setISOSensitivity(Integer.parseInt(v)); }
        };
        if (f.equals("DriveMode")) return new ModSetting(cx, "drive") {
            @SuppressWarnings("rawtypes") List raw() { return m().getSupportedDriveModes(); }
            String cur() { return m().getDriveMode(); }
            void put(CameraEx.ParametersModifier m, String v) { m.setDriveMode(v); }
        };
        if (f.equals("MeteringMode")) return new ModSetting(cx, "metering") {
            @SuppressWarnings("rawtypes") List raw() { return m().getSupportedMeteringModes(); }
            String cur() { return m().getMeteringMode(); }
            void put(CameraEx.ParametersModifier m, String v) { m.setMeteringMode(v); }
        };
        if (f.equals("PictureEffect")) return new ModSetting(cx, "effect") {
            @SuppressWarnings("rawtypes") List raw() { return m().getSupportedPictureEffects(); }
            String cur() { return m().getPictureEffect(); }
            void put(CameraEx.ParametersModifier m, String v) { m.setPictureEffect(v); }
        };
        if (f.equals("DroHdr")) return new ModSetting(cx, "DRO") {
            @SuppressWarnings("rawtypes") List raw() { return m().getSupportedDROModes(); }
            String cur() { return m().getDROMode(); }
            void put(CameraEx.ParametersModifier m, String v) { m.setDROMode(v); }
        };
        if (f.equals("FocusArea")) return new ModSetting(cx, "area") {
            @SuppressWarnings("rawtypes") List raw() { return m().getSupportedFocusAreaModes(); }
            String cur() { return m().getFocusAreaMode(); }
            void put(CameraEx.ParametersModifier m, String v) { m.setFocusAreaMode(v); }
        };
        if (f.equals("WhiteBalance")) return new Setting("wb") {
            List<String> values() { List<String> l = cx.getNormalCamera().getParameters().getSupportedWhiteBalance(); return l == null ? new ArrayList<String>() : l; }
            String current() { return cx.getNormalCamera().getParameters().getWhiteBalance(); }
            void set(String v) { Camera.Parameters p = cx.getNormalCamera().getParameters(); p.setWhiteBalance(v); cx.getNormalCamera().setParameters(p); }
        };
        if (f.equals("FocusMode")) return new Setting("focus") {
            // the camera keeps it in two parts: focus-mode (auto / dmf / manual) and, for auto, af-mode (af-s / af-a / af-c)
            List<String> values() {
                Camera.Parameters p = cx.getNormalCamera().getParameters();
                List<String> l = new ArrayList<String>();
                @SuppressWarnings("rawtypes") List af = cx.createParametersModifier(p).getSupportedAutoFocusModes();
                for (String k : new String[] { "af-s", "af-a", "af-c" }) if (af == null || af.contains(k)) l.add(k);
                List<String> fm = p.getSupportedFocusModes();
                if (fm != null && fm.contains("dmf")) l.add("dmf");
                if (fm != null && fm.contains("manual")) l.add("mf");
                return l;
            }
            String current() {
                Camera.Parameters p = cx.getNormalCamera().getParameters();
                String fm = String.valueOf(p.getFocusMode());
                if (fm.equals("manual")) return "mf";
                if (fm.equals("dmf")) return "dmf";
                return String.valueOf(cx.createParametersModifier(p).getAutoFocusMode());
            }
            void set(String v) {
                Camera.Parameters p = cx.getNormalCamera().getParameters();
                if (v.equals("mf")) p.setFocusMode("manual");
                else if (v.equals("dmf")) p.setFocusMode("dmf");
                else { p.setFocusMode("auto"); cx.createParametersModifier(p).setAutoFocusMode(v); }
                cx.getNormalCamera().setParameters(p);
                mfHeld = false;
            }
        };
        if (f.equals("ExposureCompensation")) return new Setting("ev") {
            List<String> values() {
                Camera.Parameters p = cx.getNormalCamera().getParameters();
                List<String> l = new ArrayList<String>();
                for (int v = p.getMinExposureCompensation(); v <= p.getMaxExposureCompensation(); v++) l.add(String.valueOf(v));
                Glyphs.evStep = p.getExposureCompensationStep();
                return l;
            }
            String current() { return String.valueOf(cx.getNormalCamera().getParameters().getExposureCompensation()); }
            void set(String v) { Camera.Parameters p = cx.getNormalCamera().getParameters(); p.setExposureCompensation(Integer.parseInt(v)); cx.getNormalCamera().setParameters(p); }
        };
        Log.i("keys: no strip for " + f);
        return null;
    }

    /** a setting held in CameraEx.ParametersModifier */
    abstract static class ModSetting extends Setting {
        final CameraEx cx;
        Camera.Parameters p;
        ModSetting(CameraEx cx, String title) { super(title); this.cx = cx; }
        CameraEx.ParametersModifier m() { p = cx.getNormalCamera().getParameters(); return cx.createParametersModifier(p); }
        @SuppressWarnings("rawtypes") abstract List raw();
        abstract String cur();
        abstract void put(CameraEx.ParametersModifier m, String v);
        List<String> values() {
            List<String> l = new ArrayList<String>();
            @SuppressWarnings("rawtypes") List r = raw();
            if (r != null) for (Object o : r) l.add(String.valueOf(o));
            return l;
        }
        String current() { return String.valueOf(cur()); }
        void set(String v) {
            CameraEx.ParametersModifier mm = m();
            put(mm, v);
            cx.getNormalCamera().setParameters(p);
        }
    }
}
