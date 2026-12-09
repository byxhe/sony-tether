package com.sonytether.cam;

import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;

/**
 * Korean names and small line drawings for the camera's settings, so the strip and the edges read like the camera's
 * own screen: metering, focus area and drive as pictures, the rest as short text. The drawings are this app's own
 * (frames, circles, brackets), only the idea follows the camera. Kinds: "metering", "area", "drive", "focus", "wb",
 * "dro", "effect", "iso", "ev", "fn".
 */
final class Glyphs {
    private Glyphs() {}

    /** exposure compensation step (EV per notch), for the "ev" labels */
    static float evStep = 1 / 3f;

    static String ev(float e) { return Math.abs(e) < 0.05 ? "±0.0" : String.format("%+.1f", e); }

    /** the setting's Korean title */
    static String title(String kind) {
        if (kind.equals("metering")) return "측광 모드";
        if (kind.equals("area")) return "초점 영역";
        if (kind.equals("drive")) return "드라이브 모드";
        if (kind.equals("focus")) return "초점 모드";
        if (kind.equals("wb")) return "화이트 밸런스";
        if (kind.equals("dro")) return "DRO/자동 HDR";
        if (kind.equals("effect")) return "픽처 이펙트";
        if (kind.equals("iso")) return "ISO";
        if (kind.equals("ev")) return "노출 보정";
        if (kind.equals("fn")) return "Fn";
        return kind;
    }

    /** a value's full Korean name, shown above the strip for the selected one */
    static String name(String kind, String v) {
        if (kind.equals("metering")) {
            if (v.equals("multi")) return "멀티";
            if (v.contains("center-weighted")) return "중앙 중점";
            if (v.contains("spot")) return "스폿";
            if (v.contains("average")) return "전체 화면 평균";
            if (v.contains("highlight")) return "하이라이트";
        }
        if (kind.equals("area")) {
            if (v.equals("wide")) return "와이드";
            if (v.equals("multi") || v.equals("zone")) return "존";
            if (v.equals("center")) return "중앙";
            if (v.equals("flex-spot")) return "플렉시블 스폿";
            if (v.equals("local")) return "확장 플렉시블 스폿";
            if (v.equals("spot")) return "스폿";
            if (v.contains("tracking")) return "추적";
        }
        if (kind.equals("drive")) {
            if (v.equals("single")) return "1매 촬영";
            if (v.contains("burst")) return "연속 촬영";
            if (v.equals("bracket")) return "브라케팅";
        }
        if (kind.equals("focus")) {
            if (v.equals("af-s")) return "싱글 AF";
            if (v.equals("af-a")) return "자동 AF";
            if (v.equals("af-c")) return "연속 AF";
            if (v.equals("dmf")) return "DMF (AF 후 수동)";
            if (v.equals("mf")) return "수동 초점";
        }
        if (kind.equals("wb")) {
            if (v.equals("auto")) return "자동";
            if (v.equals("daylight")) return "태양광";
            if (v.equals("shade")) return "그늘";
            if (v.equals("cloudy-daylight")) return "흐림";
            if (v.equals("incandescent")) return "백열등";
            if (v.equals("fluorescent-coolwhite")) return "형광등: 백색";
            if (v.equals("fluorescent-daywhite")) return "형광등: 주백색";
            if (v.equals("fluorescent-daylight")) return "형광등: 주광색";
            if (v.equals("warm-fluorescent")) return "형광등: 전구색";
            if (v.equals("flash")) return "플래시";
            if (v.equals("custom")) return "사용자 정의";
            if (v.equals("color-temp")) return "색온도/필터";
            if (v.equals("underwater-auto")) return "수중 자동";
        }
        if (kind.equals("dro")) {
            if (v.equals("off")) return "끄기";
            if (v.equals("auto")) return "DRO 자동";
            if (v.equals("on")) return "DRO 레벨";
        }
        if (kind.equals("effect")) {
            String[] k = { "off", "toy-camera", "pop-color", "posterization", "retro-photo", "soft-high-key", "part-color", "rough-mono",
                "soft-focus", "hdr-art", "richtone-mono", "miniature", "illust", "watercolor" };
            String[] n = { "끄기", "토이 카메라", "팝 컬러", "포스터화", "레트로 사진", "소프트 하이키", "부분 컬러", "거친 흑백",
                "소프트 포커스", "HDR 페인팅", "리치톤 흑백", "미니어처", "일러스트", "수채화" };
            for (int i = 0; i < k.length; i++) if (k[i].equals(v)) return n[i];
        }
        if (kind.equals("iso")) return v.equals("0") ? "ISO AUTO" : "ISO " + v;
        if (kind.equals("ev")) try { return ev(Integer.parseInt(v) * evStep); } catch (NumberFormatException e) { return v; }
        return v;
    }

    /** the short text in a strip cell or on the edges, when there is no drawing */
    static String label(String kind, String v) {
        if (kind.equals("focus")) return v.equals("mf") ? "MF" : v.equals("dmf") ? "DMF" : v.toUpperCase();
        if (kind.equals("wb")) return Exposure.wbShort(v);
        if (kind.equals("dro")) return v.equals("off") ? "OFF" : v.equals("auto") ? "D-R AUTO" : "D-R Lv";
        if (kind.equals("effect")) return v.equals("off") ? "OFF" : name(kind, v);
        if (kind.equals("iso")) return v.equals("0") ? "AUTO" : v;
        return name(kind, v);
    }

    static boolean hasDrawing(String kind, String v) {
        return kind.equals("metering") || kind.equals("area") || kind.equals("drive")
            || (kind.equals("wb") && (v.equals("daylight") || v.equals("cloudy-daylight") || v.equals("shade")));
    }

    /** draws the value in a box {@code s} wide centred on (x, y), in the paint's colour. False when there is no drawing. */
    static boolean draw(Canvas c, String kind, String v, float x, float y, float s, Paint line, Paint fill) {
        if (!hasDrawing(kind, v)) return false;
        float h = s * 0.72f;                               // the 3:2 frame most of them sit in
        RectF frame = new RectF(x - s / 2, y - h / 2, x + s / 2, y + h / 2);
        line.setStyle(Paint.Style.STROKE);
        fill.setColor(line.getColor());
        if (kind.equals("metering")) {
            if (v.equals("multi")) {
                c.drawRect(frame, line);
                c.drawCircle(x, y, h * 0.28f, line);
                c.drawLine(frame.left, y, x - h * 0.28f, y, line);
                c.drawLine(x + h * 0.28f, y, frame.right, y, line);
                c.drawCircle(x, y, h * 0.06f, fill);
            } else if (v.contains("center-weighted")) {
                c.drawRect(frame, line);
                c.drawCircle(x, y, h * 0.34f, line);
            } else if (v.contains("spot")) {
                c.drawRect(frame, line);
                c.drawCircle(x, y, h * 0.16f, line);
                c.drawCircle(x, y, h * 0.05f, fill);
            } else if (v.contains("average")) {
                c.drawRect(frame, line);
                RectF in = new RectF(frame);
                in.inset(s * 0.12f, h * 0.18f);
                c.drawRect(in, line);
            } else {                                        // highlight: a small burst
                c.drawRect(frame, line);
                float r = h * 0.26f;
                for (int i = 0; i < 4; i++) {
                    double a = Math.PI / 4 * i;
                    float dx = (float) Math.cos(a) * r, dy = (float) Math.sin(a) * r;
                    c.drawLine(x - dx, y - dy, x + dx, y + dy, line);
                }
            }
            return true;
        }
        if (kind.equals("area")) {
            if (v.equals("wide")) corners(c, frame, s * 0.18f, line);
            else if (v.equals("multi") || v.equals("zone")) {
                float g = h * 0.2f;
                for (int i = -1; i <= 1; i++) for (int j = -1; j <= 1; j++)
                    c.drawRect(x + i * g * 1.3f - g / 2, y + j * g * 1.3f - g / 2, x + i * g * 1.3f + g / 2, y + j * g * 1.3f + g / 2, line);
            } else if (v.equals("center")) {
                c.drawRect(frame, line);
                corners(c, new RectF(x - h * 0.22f, y - h * 0.22f, x + h * 0.22f, y + h * 0.22f), h * 0.12f, line);
            } else if (v.equals("flex-spot") || v.equals("spot")) {
                RectF sq = new RectF(x - h * 0.2f, y - h * 0.2f, x + h * 0.2f, y + h * 0.2f);
                c.drawRect(sq, line);
                float a = h * 0.44f;                           // arrows: the spot moves
                c.drawLine(x - a, y, x - h * 0.28f, y, line); c.drawLine(x + h * 0.28f, y, x + a, y, line);
                c.drawLine(x, y - a, x, y - h * 0.28f, line); c.drawLine(x, y + h * 0.28f, x, y + a, line);
            } else if (v.equals("local")) {
                c.drawRect(x - h * 0.14f, y - h * 0.14f, x + h * 0.14f, y + h * 0.14f, line);
                float d = h * 0.32f, r = h * 0.05f;
                c.drawCircle(x - d, y, r, fill); c.drawCircle(x + d, y, r, fill);
                c.drawCircle(x, y - d, r, fill); c.drawCircle(x, y + d, r, fill);
            } else {
                c.drawRect(frame, line);
                c.drawCircle(x, y, h * 0.22f, line);
            }
            return true;
        }
        if (kind.equals("drive")) {
            float w = s * 0.5f, hh = h * 0.7f;
            if (v.contains("burst")) {
                c.drawRect(x - w / 2 + s * 0.1f, y - hh / 2 - h * 0.1f, x + w / 2 + s * 0.1f, y + hh / 2 - h * 0.1f, line);
                fill.setColor(0xff000000);
                c.drawRect(x - w / 2 - s * 0.06f, y - hh / 2 + h * 0.06f, x + w / 2 - s * 0.06f, y + hh / 2 + h * 0.06f, fill);
                fill.setColor(line.getColor());
                c.drawRect(x - w / 2 - s * 0.06f, y - hh / 2 + h * 0.06f, x + w / 2 - s * 0.06f, y + hh / 2 + h * 0.06f, line);
            } else if (v.equals("bracket")) {
                c.drawRect(x - w / 2, y - hh / 2, x + w / 2, y + hh / 2, line);
                c.drawLine(x - w * 0.25f, y, x + w * 0.25f, y, line);
                c.drawLine(x - w * 0.95f, y - hh * 0.3f, x - w * 0.95f, y + hh * 0.3f, line);
                c.drawLine(x + w * 0.95f, y - hh * 0.3f, x + w * 0.95f, y + hh * 0.3f, line);
            } else {
                c.drawRect(x - w / 2, y - hh / 2, x + w / 2, y + hh / 2, line);
            }
            return true;
        }
        if (kind.equals("wb")) {
            if (v.equals("daylight")) {
                float r = h * 0.2f;
                c.drawCircle(x, y, r, line);
                for (int i = 0; i < 8; i++) {
                    double a = Math.PI / 4 * i;
                    c.drawLine(x + (float) Math.cos(a) * r * 1.5f, y + (float) Math.sin(a) * r * 1.5f,
                        x + (float) Math.cos(a) * r * 2.1f, y + (float) Math.sin(a) * r * 2.1f, line);
                }
            } else if (v.equals("cloudy-daylight")) {
                Path p = new Path();
                float r = h * 0.18f;
                p.addCircle(x - r, y + r * 0.3f, r, Path.Direction.CW);
                p.addCircle(x + r * 0.2f, y - r * 0.4f, r * 1.3f, Path.Direction.CW);
                p.addCircle(x + r * 1.3f, y + r * 0.3f, r, Path.Direction.CW);
                c.drawPath(p, line);
                c.drawLine(x - r * 2, y + r * 1.3f, x + r * 2.3f, y + r * 1.3f, line);
            } else {                                            // shade: a roof
                float r = h * 0.4f;
                c.drawLine(x - r * 1.3f, y, x, y - r, line);
                c.drawLine(x, y - r, x + r * 1.3f, y, line);
                c.drawLine(x - r, y, x - r, y + r, line);
                c.drawLine(x + r, y, x + r, y + r, line);
            }
            return true;
        }
        return false;
    }

    private static void corners(Canvas c, RectF r, float len, Paint line) {
        c.drawLine(r.left, r.top, r.left + len, r.top, line); c.drawLine(r.left, r.top, r.left, r.top + len, line);
        c.drawLine(r.right, r.top, r.right - len, r.top, line); c.drawLine(r.right, r.top, r.right, r.top + len, line);
        c.drawLine(r.left, r.bottom, r.left + len, r.bottom, line); c.drawLine(r.left, r.bottom, r.left, r.bottom - len, line);
        c.drawLine(r.right, r.bottom, r.right - len, r.bottom, line); c.drawLine(r.right, r.bottom, r.right, r.bottom - len, line);
    }
}
