package com.sonytether.cam;

import android.graphics.Rect;
import android.hardware.Camera;

import com.sony.scalar.hardware.CameraEx;

/**
 * Touch focus and remote manual focus. Both are experimental on the a6500: setFocusPoint's coordinate space is not
 * documented, so every call logs what the camera reports back, for tuning the mapping. Main thread only.
 */
final class Focus {
    private Focus() {}

    /** focus at (x, y), each 0..1 across the live view */
    static String touch(CameraEx cx, float x, float y) {
        int fx = Math.round((x * 2 - 1) * 1000), fy = Math.round((y * 2 - 1) * 1000);   // Android Camera.Area space
        try {
            Camera cam = cx.getNormalCamera();
            Camera.Parameters p = cam.getParameters();
            CameraEx.ParametersModifier m = cx.createParametersModifier(p);
            String before = m.getFocusAreaMode();
            m.setFocusAreaMode(CameraEx.ParametersModifier.FOCUS_AREA_MODE_FLEX_SPOT);
            m.setFocusPoint(fx, fy);
            cam.setParameters(p);
            Log.i("focus: touch " + x + "," + y + " -> setFocusPoint(" + fx + "," + fy + "), area mode " + before + " -> "
                + cx.createParametersModifier(cam.getParameters()).getFocusAreaMode() + " " + areas(cx));
            return "{\"ok\":true}";
        } catch (Throwable t) {
            Log.e("focus touch", t);
            return "{\"error\":" + Events.q(String.valueOf(t)) + "}";
        }
    }

    /** nudge focus: d < 0 nearer, d > 0 farther; |d| = 1 fine, 2 coarse */
    static String drive(CameraEx cx, int d) {
        try {
            int dir = d < 0 ? CameraEx.FOCUS_DRIVE_DIRECTION_NEAR : CameraEx.FOCUS_DRIVE_DIRECTION_FAR;
            int amount = Math.abs(d) >= 2 ? 10 : 1;
            cx.startOneShotFocusDrive(dir, amount);
            Log.i("focus: drive dir=" + dir + " amount=" + amount);
            return "{\"ok\":true}";
        } catch (Throwable t) {
            Log.e("focus drive", t);
            return "{\"error\":" + Events.q(String.valueOf(t)) + "}";
        }
    }

    private static String areas(CameraEx cx) {
        StringBuilder b = new StringBuilder("[");
        try {
            CameraEx.FocusAreaInfos[] infos = cx.getFocusAreaInfos(0);
            if (infos != null) for (CameraEx.FocusAreaInfos i : infos) {
                b.append(i.focusAreaMode).append(':');
                if (i.rectInfos != null) for (int k = 0; k < i.rectInfos.length && k < 3; k++) {
                    Rect r = i.rectInfos[k].rect;
                    b.append(r == null ? "null" : r.toShortString()).append(' ');
                }
                b.append("; ");
            }
        } catch (Throwable t) { b.append(t); }
        return b.append(']').toString();
    }
}
