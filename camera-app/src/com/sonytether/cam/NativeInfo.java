package com.sonytether.cam;

import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.hardware.Camera;
import android.os.BatteryManager;

import com.sony.scalar.hardware.CameraEx;
import com.sony.scalar.provider.AvindexStore;

/**
 * What the camera's own shooting screen shows, read from the camera: exposure, drive, focus, metering, white balance,
 * DRO, picture effect, image size / aspect / quality, shots left and battery. One snapshot, refreshed by the activity;
 * the Hud draws it. Labels follow the camera's own short forms (AF-S, AWB, DRO AUTO) but are text, not Sony artwork.
 */
final class NativeInfo {
    String mode = "", shutter = "", aperture = "", ev = "", iso = "";
    float evValue;          // exposure compensation in EV, for the scale
    String drive = "", afMode = "", area = "", metering = "", wb = "", wbShift = "", dro = "", effect = "";
    String aspect = "", size = "", quality = "";
    // the camera's own values, for the Hud's drawings and Korean names (Glyphs)
    String driveRaw = "", meteringRaw = "", areaRaw = "", focusRaw = "", wbRaw = "", droRaw = "", effectRaw = "";
    int shotsLeft = -1, battery = -1;
    boolean manualFocus, aeLock, silent;

    private static long lastSlow;
    private static int cachedShots = -1, cachedBattery = -1;

    static NativeInfo read(Context ctx, CameraEx cx) {
        NativeInfo n = new NativeInfo();
        if (cx == null) return n;
        try {
            Camera.Parameters p = cx.getNormalCamera().getParameters();
            CameraEx.ParametersModifier m = cx.createParametersModifier(p);
            String scene = String.valueOf(p.getSceneMode());
            n.mode = Exposure.modeLetter(scene);
            n.shutter = Exposure.shutter(m.getShutterSpeed());
            int ap = m.getAperture();
            n.aperture = ap <= 0 ? "F--" : String.format("F%.1f", ap >= 100 ? ap / 100f : ap / 10f);
            n.evValue = p.getExposureCompensation() * p.getExposureCompensationStep();
            n.ev = Math.abs(n.evValue) < 0.05 ? "±0.0" : String.format("%+.1f", n.evValue);
            int iso = m.getISOSensitivity();
            n.iso = iso == 0 ? "AUTO" : String.valueOf(iso);
            n.driveRaw = safe(m.getDriveMode());
            n.drive = drive(n.driveRaw);
            String focus = String.valueOf(p.getFocusMode());
            n.manualFocus = focus.contains("manual") || focus.equals("fixed");
            n.afMode = n.manualFocus ? "MF" : focus.equals("dmf") ? "DMF" : af(safe(m.getAutoFocusMode()), focus);
            n.focusRaw = n.afMode.toLowerCase();
            n.areaRaw = safe(m.getFocusAreaMode());
            n.area = area(n.areaRaw);
            n.meteringRaw = safe(m.getMeteringMode());
            n.metering = metering(n.meteringRaw);
            n.wbRaw = String.valueOf(p.getWhiteBalance());
            n.wb = Exposure.wbShort(n.wbRaw);
            try {
                int cc = m.getWhiteBalanceShiftCC(), lb = m.getWhiteBalanceShiftLB();
                n.wbShift = (lb == 0 && cc == 0) ? "" : (lb > 0 ? "A" + lb : lb < 0 ? "B" + (-lb) : "") + (cc > 0 ? " M" + cc : cc < 0 ? " G" + (-cc) : "");
            } catch (Throwable t) {}
            n.droRaw = safe(m.getDROMode());
            n.dro = dro(n.droRaw, m);
            n.effectRaw = safe(m.getPictureEffect());
            n.effect = effect(n.effectRaw);
            n.aspect = safe(m.getImageAspectRatio());
            n.size = size(safe(m.getImageSize()));
            n.quality = quality(p);
            n.silent = "true".equals(p.get("silent-shutter-mode"));
            n.aeLock = "locked".equals(safe(m.getAutoExposureLock())) || "lock".equals(safe(m.getAutoExposureLock()));
        } catch (Throwable t) { Log.e("native info", t); }
        // the slow ones every few seconds
        long now = System.currentTimeMillis();
        if (now - lastSlow > 4000) {
            lastSlow = now;
            try {
                String[] ids = AvindexStore.getExternalMediaIds();
                if (ids != null && ids.length > 0) cachedShots = AvindexStore.Images.getAvailableCount(ids[0]);
            } catch (Throwable t) {}
            try {
                Intent b = ctx.registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
                int level = b.getIntExtra(BatteryManager.EXTRA_LEVEL, -1), scale = b.getIntExtra(BatteryManager.EXTRA_SCALE, 100);
                cachedBattery = level < 0 ? -1 : level * 100 / Math.max(1, scale);
            } catch (Throwable t) {}
        }
        n.shotsLeft = cachedShots;
        n.battery = cachedBattery;
        return n;
    }

    /** every Camera.Parameters key once, to learn names this camera uses (quality, creative style, …) */
    static void dumpParameters(CameraEx cx) {
        try {
            String flat = cx.getNormalCamera().getParameters().flatten();
            for (int i = 0; i < flat.length(); i += 900) Log.i("params: " + flat.substring(i, Math.min(flat.length(), i + 900)));
        } catch (Throwable t) { Log.e("params dump", t); }
    }

    private static String safe(String s) { return s == null ? "" : s; }

    private static String drive(String d) {
        if (d.equals("single")) return "1";
        if (d.contains("burst")) return "CONT";
        if (d.equals("bracket")) return "BRK";
        return d.toUpperCase();
    }

    private static String af(String afMode, String focus) {
        String s = (afMode + " " + focus).toLowerCase();
        if (s.contains("continuous") || s.contains("afc") || s.contains("af-c")) return "AF-C";
        if (s.contains("af-a")) return "AF-A";
        if (s.contains("dmf")) return "DMF";
        return "AF-S";
    }

    private static String area(String a) {
        if (a.equals("wide")) return "[  ]";
        if (a.equals("center")) return "[·]";
        if (a.contains("flex")) return "[+]";
        if (a.equals("local")) return "[:]";
        if (a.contains("tracking")) return "[T]";
        if (a.equals("zone") || a.contains("multi")) return "[#]";
        return a.isEmpty() ? "" : "[" + a.charAt(0) + "]";
    }

    private static String metering(String m) {
        if (m.equals("multi")) return "(●)";
        if (m.contains("center-weighted")) return "( ● )";
        if (m.contains("spot") || m.equals("center")) return "( · )";
        if (m.contains("average")) return "[   ]";
        if (m.contains("highlight")) return "(*)";
        return m;
    }

    private static String dro(String mode, CameraEx.ParametersModifier m) {
        if (mode.equals("off")) return "D-R OFF";
        if (mode.equals("auto")) return "D-R AUTO";
        try { return "D-R Lv" + m.getDROLevel(); } catch (Throwable t) { return "D-R"; }
    }

    private static String effect(String e) {
        if (e.isEmpty() || e.equals("off") || e.equals("none")) return "";
        return Glyphs.name("effect", e);
    }

    private static String size(String s) {
        if (s.equals("large")) return "L";
        if (s.equals("midium") || s.equals("medium")) return "M";
        if (s.equals("small")) return "S";
        return s.toUpperCase();
    }

    /** JPEG quality / RAW from the raw parameters (names differ by model: probed in the log) */
    private static String quality(Camera.Parameters p) {
        String q = p.get("sony-jpeg-quality");
        if (q == null) q = p.get("jpeg-quality-mode");
        if (q == null) q = p.get("image-quality");
        if (q == null) return "";
        q = q.toLowerCase();
        if (q.contains("raw") && q.contains("jpeg")) return "RAW+J";
        if (q.contains("raw")) return "RAW";
        if (q.contains("extra")) return "X.FINE";
        if (q.contains("fine")) return "FINE";
        if (q.contains("std") || q.contains("standard")) return "STD";
        return q.toUpperCase();
    }
}
