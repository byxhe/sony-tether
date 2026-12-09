package com.sonytether.cam;

import android.hardware.Camera;
import android.util.Pair;

import com.sony.scalar.hardware.CameraEx;

import java.util.List;

/**
 * Reads and changes exposure settings. Aperture and shutter step one notch at a time (what they can reach depends on
 * the mode dial: A/S/M); ISO, exposure compensation and white balance are set from the camera's supported lists.
 * Must be called on the main thread.
 */
final class Exposure {
    private Exposure() {}

    static String apply(CameraEx cx, String op) {
        Camera cam = cx.getNormalCamera();
        if (op != null && op.length() > 0) {
            try {
                java.util.regex.Matcher notch = java.util.regex.Pattern.compile("^(ap|ss)([+-])(\\d*)$").matcher(op);
                if (notch.matches()) {                                   // "ss+" one notch, "ss+5" five (a fast phone dial)
                    int n = notch.group(3).length() == 0 ? 1 : Math.min(30, Integer.parseInt(notch.group(3)));
                    for (int k = 0; k < n; k++) step(cx, notch.group(1) + notch.group(2));
                }
                else {
                    int eq = op.indexOf('=');
                    String k = eq < 0 ? op : op.substring(0, eq), v = eq < 0 ? "" : op.substring(eq + 1);
                    Camera.Parameters p = cam.getParameters();
                    CameraEx.ParametersModifier m = cx.createParametersModifier(p);
                    if (k.equals("iso")) m.setISOSensitivity(Integer.parseInt(v));
                    else if (k.equals("ev")) p.setExposureCompensation(Integer.parseInt(v));
                    else if (k.equals("wb")) p.setWhiteBalance(v);
                    else if (k.equals("scene")) p.setSceneMode(v);   // P/A/S/M; the physical mode dial may overrule it
                    else return "{\"error\":" + Events.q("unknown op " + op) + "}";
                    cam.setParameters(p);
                    if (k.equals("scene")) {
                        String now = String.valueOf(cam.getParameters().getSceneMode());
                        Log.i("exposure: scene " + v + " requested, camera now " + now);
                        if (!now.equals(v)) {
                            String st = state(cx);
                            return st.substring(0, st.length() - 1) + ",\"error\":" + Events.q("모드 다이얼이 우선이라 바꿀 수 없어요 (" + now + ")") + "}";
                        }
                    }
                }
                Log.i("exposure " + op);
            } catch (Throwable t) {
                Log.e("exposure " + op, t);
                return "{\"error\":" + Events.q(String.valueOf(t)) + "}";
            }
        }
        return state(cx);
    }

    /**
     * A dial turn, like the camera's own dials: {@code top} is the upper dial, otherwise the rear wheel.
     * As the a6500 is set up ("Dial/Wheel Setup: wheel = aperture, dial = shutter", "Dial/Wheel Ev Comp: dial"):
     * M: top = shutter, wheel = aperture. A: top = compensation, wheel = aperture. S: top = compensation,
     * wheel = shutter. P and the rest: top = compensation, wheel = program shift (compensation when there is none).
     */
    static String dial(CameraEx cx, boolean top, int dir) {
        String scene;
        try { scene = String.valueOf(cx.getNormalCamera().getParameters().getSceneMode()); } catch (Throwable t) { scene = ""; }
        String op;
        if (scene.equals(CameraEx.ParametersModifier.SCENE_MODE_MANUAL_EXPOSURE)) op = top ? ss(dir) : ap(dir);
        else if (scene.equals(CameraEx.ParametersModifier.SCENE_MODE_APERTURE_PRIORITY)) op = top ? ev(cx, dir) : ap(dir);
        else if (scene.equals(CameraEx.ParametersModifier.SCENE_MODE_SHUTTER_PRIORITY)) op = top ? ev(cx, dir) : ss(dir);
        else if (!top && scene.equals(CameraEx.ParametersModifier.SCENE_MODE_PROGRAM_AUTO)) {
            try { cx.adjustProgramLine(dir); return state(cx); } catch (Throwable t) { op = ev(cx, dir); }
        }
        else op = ev(cx, dir);
        return op == null ? state(cx) : apply(cx, op);
    }

    /** one ISO notch along the supported list */
    @SuppressWarnings("rawtypes")
    static String isoStep(CameraEx cx, int dir) {
        try {
            CameraEx.ParametersModifier m = cx.createParametersModifier(cx.getNormalCamera().getParameters());
            List l = m.getSupportedISOSensitivities();
            int cur = m.getISOSensitivity(), i = l.indexOf(Integer.valueOf(cur));
            int next = i < 0 ? 0 : Math.max(0, Math.min(l.size() - 1, i + dir));
            if (i == next) return state(cx);
            return apply(cx, "iso=" + l.get(next));
        } catch (Throwable t) { Log.e("iso step", t); return state(cx); }
    }

    private static String ss(int dir) { return dir > 0 ? "ss+" : "ss-"; }

    private static String ap(int dir) { return dir > 0 ? "ap+" : "ap-"; }

    private static String ev(CameraEx cx, int dir) {
        Camera.Parameters p = cx.getNormalCamera().getParameters();
        int v = p.getExposureCompensation() + (dir > 0 ? 1 : -1);
        if (v < p.getMinExposureCompensation() || v > p.getMaxExposureCompensation()) return null;
        return "ev=" + v;
    }

    /**
     * One notch of aperture or shutter. The camera applies increment/decrement a moment later (the value read right
     * after has not moved yet), and the change listeners report the new value. Calling adjust… as well, as this did
     * before, moved two notches per click.
     */
    static void step(CameraEx cx, String op) {
        boolean ap = op.startsWith("ap"), up = op.endsWith("+");
        if (ap) { if (up) cx.incrementAperture(); else cx.decrementAperture(); }
        else { if (up) cx.incrementShutterSpeed(); else cx.decrementShutterSpeed(); }
    }

    static String aperture(int raw) { return raw <= 0 ? "F--" : String.format("F%.1f", raw >= 100 ? raw / 100f : raw / 10f); }

    /** what the lens / mode allows, from the change listeners (null until the first change arrives) */
    static volatile CameraEx.ApertureInfo apertureInfo;
    static volatile CameraEx.ShutterSpeedInfo shutterInfo;

    static String state(CameraEx cx) {
        StringBuilder b = new StringBuilder("{\"type\":\"exposure\"");
        try {
            Camera.Parameters p = cx.getNormalCamera().getParameters();
            CameraEx.ParametersModifier m = cx.createParametersModifier(p);
            b.append(",\"aperture\":").append(m.getAperture());
            b.append(",\"shutter\":").append(Events.q(shutter(m.getShutterSpeed())));
            b.append(",\"iso\":").append(m.getISOSensitivity());
            b.append(",\"isoList\":").append(list(m.getSupportedISOSensitivities()));
            b.append(",\"ev\":").append(p.getExposureCompensation());
            b.append(",\"evMin\":").append(p.getMinExposureCompensation());
            b.append(",\"evMax\":").append(p.getMaxExposureCompensation());
            b.append(",\"evStep\":").append(p.getExposureCompensationStep());
            b.append(",\"wb\":").append(Events.q(String.valueOf(p.getWhiteBalance())));
            b.append(",\"wbList\":").append(list(p.getSupportedWhiteBalance()));
            b.append(",\"scene\":").append(Events.q(String.valueOf(p.getSceneMode())));
            b.append(",\"sceneList\":").append(list(p.getSupportedSceneModes()));
            CameraEx.ApertureInfo ai = apertureInfo;
            if (ai != null) b.append(",\"apMin\":").append(ai.currentAvailableMin).append(",\"apMax\":").append(ai.currentAvailableMax);
            CameraEx.ShutterSpeedInfo si = shutterInfo;
            if (si != null) {
                b.append(",\"ssMin\":").append(Events.q(shutter(new Pair<Integer, Integer>(si.currentAvailableMin_n, si.currentAvailableMin_d))));
                b.append(",\"ssMax\":").append(Events.q(shutter(new Pair<Integer, Integer>(si.currentAvailableMax_n, si.currentAvailableMax_d))));
            }
        } catch (Throwable t) {
            Log.e("exposure state", t);
            b.append(",\"error\":").append(Events.q(String.valueOf(t)));
        }
        return b.append('}').toString();
    }

    private static int lastRawAperture = Integer.MIN_VALUE;

    /** the exposure mode as the camera prints it */
    static String modeLetter(String scene) { return mode(scene); }

    /** short white balance label, as on the camera (AWB, ☀ daylight → DAY …) */
    static String wbShort(String w) {
        if (w == null) return "?";
        if (w.equals("auto")) return "AWB";
        if (w.equals("daylight")) return "DAY";
        if (w.equals("cloudy-daylight")) return "CLOUD";
        if (w.equals("shade")) return "SHADE";
        if (w.equals("incandescent")) return "TUNG";
        if (w.startsWith("fluorescent")) return "FLUO";
        if (w.equals("flash")) return "FLASH";
        return w.toUpperCase();
    }

    private static String mode(String scene) {
        if (scene.equals(CameraEx.ParametersModifier.SCENE_MODE_MANUAL_EXPOSURE)) return "M";
        if (scene.equals(CameraEx.ParametersModifier.SCENE_MODE_APERTURE_PRIORITY)) return "A";
        if (scene.equals(CameraEx.ParametersModifier.SCENE_MODE_SHUTTER_PRIORITY)) return "S";
        if (scene.equals(CameraEx.ParametersModifier.SCENE_MODE_PROGRAM_AUTO)) return "P";
        return "AUTO";
    }

    private static String wb(String w) {
        if (w == null) return "?";
        if (w.equals("auto")) return "AWB";
        return w.toUpperCase();
    }

    /** one line for the camera screen, like the camera's own readout */
    static String summary(CameraEx cx) {
        try {
            Camera.Parameters p = cx.getNormalCamera().getParameters();
            CameraEx.ParametersModifier m = cx.createParametersModifier(p);
            int ap = m.getAperture(), iso = m.getISOSensitivity();
            if (ap != lastRawAperture) { lastRawAperture = ap; Log.i("exposure: raw aperture " + ap + ", shutter " + shutter(m.getShutterSpeed())); }
            float ev = p.getExposureCompensation() * p.getExposureCompensationStep();
            String f = ap <= 0 ? "F--" : String.format("F%.1f", ap >= 100 ? ap / 100f : ap / 10f);
            return mode(String.valueOf(p.getSceneMode())) + "   " + f + "   " + shutter(m.getShutterSpeed()) + "   " + (iso == 0 ? "ISO AUTO" : "ISO " + iso)
                + "   " + (Math.abs(ev) < 0.05 ? "\u00b10.0" : String.format("%+.1f", ev)) + "   WB " + wb(p.getWhiteBalance());
        } catch (Throwable t) { return "exposure: " + t; }
    }

    @SuppressWarnings("rawtypes")
    static String shutter(Pair ss) {
        if (ss == null) return "?";
        int n = ((Number) ss.first).intValue(), d = ((Number) ss.second).intValue();
        if (d == 0) return "BULB";
        if (n == 1 && d > 1) return "1/" + d;
        if (n % d == 0) return (n / d) + "\"";
        return String.format("%.1f\"", n / (float) d);
    }

    @SuppressWarnings("rawtypes")
    private static String list(List l) {
        StringBuilder b = new StringBuilder("[");
        if (l != null) for (int i = 0; i < l.size(); i++) {
            if (i > 0) b.append(',');
            Object o = l.get(i);
            b.append(o instanceof Number ? o.toString() : Events.q(String.valueOf(o)));
        }
        return b.append(']').toString();
    }
}
