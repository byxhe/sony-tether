package com.sonytether.cam;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.view.View;

/**
 * The shooting screen, laid out like the a6500's own (DISP cycles the same three ways):
 *  BASIC  – the picture with the exposure row along the bottom (and the grid / focus frame from OverlayView)
 *  FULL   – plus the camera's status around the edges: shots left, aspect, size, quality, battery on top; mode,
 *           drive, focus mode and area on the left; metering, white balance, DRO and picture effect on the right
 *  PANEL  – "for viewfinder": the monitor shows only an information panel (exposure scale, values, settings grid);
 *           the picture is in the viewfinder
 * Tether's own state (phone link, photos sent) is one small line, and its notices appear briefly. A settings popup
 * (drive, ISO, metering …) floats at the bottom like the camera's own, in Korean, with this app's own drawings for
 * metering, focus area and drive (Glyphs); no Sony artwork.
 */
final class Hud extends View {
    static final int BASIC = 0, FULL = 1, PANEL = 2;
    /** the app draws a 4:3 frame that the a6500 stretches over its 16:9 panel: text drawn this much narrower looks right */
    static final float SCALE_X = 0.75f;

    private NativeInfo info = new NativeInfo();
    private int mode = BASIC;
    private boolean finder;              // the viewfinder is showing the app: PANEL then shows the picture there
    private String link = "";            // "● 폰 연결됨" etc.
    private int linkColor = 0xffdddddd;
    private String notice;               // shown for a few seconds
    private long noticeUntil;
    // popup: the setting's kind (Glyphs) and the camera's values
    private String popKind;
    private String[] popItems;
    private int popIndex;

    private final Paint text = new Paint(Paint.ANTI_ALIAS_FLAG), big = new Paint(Paint.ANTI_ALIAS_FLAG),
        small = new Paint(Paint.ANTI_ALIAS_FLAG), line = new Paint(Paint.ANTI_ALIAS_FLAG), fill = new Paint(Paint.ANTI_ALIAS_FLAG);

    Hud(Context c, Typeface korean) {
        super(c);
        for (Paint p : new Paint[] { text, big, small }) {
            p.setTextScaleX(SCALE_X);           // the 4:3 frame is shown on a wide panel: narrow the letters back
            p.setColor(0xffffffff);
            p.setShadowLayer(2, 0, 1, 0xff000000);
        }
        // sizes match the camera's own screen on the 640×480 frame (the first ones were too small to read)
        text.setTextSize(28);
        big.setTextSize(40);
        small.setTextSize(20);
        small.setTypeface(korean);
        line.setColor(0xffffffff);
        line.setStrokeWidth(2);
        line.setStyle(Paint.Style.STROKE);
    }

    void setInfo(NativeInfo i) { info = i; invalidate(); }

    /** a value the dials just changed, shown at once (the full read follows a moment later) */
    void quick(String what, String value) {
        if (what.equals("iso")) info.iso = value;
        else if (what.equals("ev")) info.ev = value;
        else if (what.equals("shutter")) info.shutter = value;
        else if (what.equals("aperture")) info.aperture = value;
        invalidate();
    }

    /** the current info, for a quick change to start from */
    NativeInfo info() { return info; }

    int mode() { return mode; }

    void setMode(int m) { mode = m; invalidate(); }

    void setFinder(boolean f) { if (f != finder) { finder = f; invalidate(); } }

    int nextMode() { setMode((mode + 1) % 3); return mode; }

    void setLink(String s, int color) { link = s; linkColor = color; invalidate(); }

    void notice(String s) {
        notice = s;
        noticeUntil = System.currentTimeMillis() + 3000;
        invalidate();
        postInvalidateDelayed(3100);
    }

    void showPopup(String kind, String[] values, int index) {
        popKind = kind;
        popItems = values;
        popIndex = index;
        invalidate();
    }

    void hidePopup() { popKind = null; popItems = null; invalidate(); }

    boolean popupShown() { return popItems != null; }

    @Override
    protected void onSizeChanged(int w, int h, int ow, int oh) { Log.i("hud: " + w + "x" + h); }

    @Override
    protected void onDraw(Canvas c) {
        int w = getWidth(), h = getHeight();
        if (mode == PANEL && !finder) drawPanel(c, w, h);
        else {
            drawBottomRow(c, w, h);
            if (mode == FULL || mode == PANEL) drawEdges(c, w, h);   // the viewfinder in PANEL shows the full readout
        }
        // Tether: one small line at the top right, and a passing notice
        small.setColor(linkColor);
        small.setTextAlign(Paint.Align.RIGHT);
        c.drawText(link, w - 10, mode == FULL ? 62 : 26, small);
        small.setTextAlign(Paint.Align.LEFT);
        if (notice != null && System.currentTimeMillis() < noticeUntil) {
            small.setColor(0xffffffff);
            float tw = small.measureText(notice);
            fill.setColor(0xb0000000);
            c.drawRoundRect(new RectF(w / 2f - tw / 2 - 12, h * 0.16f - 25, w / 2f + tw / 2 + 12, h * 0.16f + 9), 6, 6, fill);
            small.setTextAlign(Paint.Align.CENTER);
            c.drawText(notice, w / 2f, h * 0.16f, small);
            small.setTextAlign(Paint.Align.LEFT);
        }
        if (popItems != null) drawPopup(c, w, h);
    }

    /** shutter · aperture · ±EV · ISO along the bottom, like BASIC on the camera */
    private void drawBottomRow(Canvas c, int w, int h) {
        float y = h - 14;
        text.setTextSize(34);
        text.setTextAlign(Paint.Align.LEFT);
        c.drawText(info.shutter, w * 0.07f, y, text);
        c.drawText(info.aperture, w * 0.30f, y, text);
        c.drawText(info.ev, w * 0.50f, y, text);
        c.drawText("ISO " + info.iso, w * 0.70f, y, text);
        if (info.aeLock) c.drawText("✱", w * 0.03f, y, text);
        if (info.silent && mode == BASIC) silentMark(c, 26, 24);
    }

    /** silent shooting: a shutter with a slash, this app's own drawing */
    private void silentMark(Canvas c, float x, float y) {
        c.save();
        c.scale(SCALE_X, 1, x, y);
        line.setStrokeWidth(2);
        line.setColor(0xffffffff);
        c.drawCircle(x, y, 9, line);
        c.drawCircle(x, y, 4, line);
        c.drawLine(x - 12, y + 12, x + 12, y - 12, line);
        c.restore();
    }

    /** the status around the edges in FULL */
    private void drawEdges(Canvas c, int w, int h) {
        small.setColor(0xffffffff);
        text.setTextSize(24);
        float top = 30;
        String shots = info.shotsLeft < 0 ? "" : "▭ " + info.shotsLeft;
        c.drawText(shots, w * 0.08f, top, text);
        c.drawText(info.aspect, w * 0.30f, top, text);
        c.drawText(info.size, w * 0.40f, top, text);
        c.drawText(info.quality, w * 0.46f, top, text);
        if (info.silent) silentMark(c, w * 0.62f, top - 8);
        if (info.battery >= 0) {
            text.setTextAlign(Paint.Align.RIGHT);
            c.drawText(info.battery + "%", w - 10, top, text);
            text.setTextAlign(Paint.Align.LEFT);
        }
        // left column: mode, drive, focus mode, area
        big.setTextSize(46);
        c.drawText(info.mode, 12, 86, big);
        icon(c, "drive", info.driveRaw, info.drive, 12, 136, false);
        boxed(c, info.afMode, 12, 190, false);
        icon(c, "area", info.areaRaw, info.area, 12, 244, false);
        // right column: metering, WB (+shift), DRO, effect
        icon(c, "metering", info.meteringRaw, info.metering, w - 12, 86, true);
        float y = 140;
        icon(c, "wb", info.wbRaw, info.wb, w - 12, y, true);
        if (!info.wbShift.isEmpty()) { small.setTextAlign(Paint.Align.RIGHT); c.drawText(info.wbShift, w - 12, y + 18, small); small.setTextAlign(Paint.Align.LEFT); y += 22; }
        y += 54;
        boxed(c, info.dro, w - 12, y, true);
        y += 54;
        if (!info.effect.isEmpty()) { small.setTextAlign(Paint.Align.RIGHT); c.drawText(info.effect, w - 12, y, small); small.setTextAlign(Paint.Align.LEFT); }
        // which dial does what, as on the camera
        small.setColor(0xffcccccc);
        String guide = dialGuide();
        small.setTextAlign(Paint.Align.RIGHT);
        small.setTextSize(26);
        c.drawText(guide, w - 12, h - 60, small);
        small.setTextSize(20);
        small.setTextAlign(Paint.Align.LEFT);
    }

    private String dialGuide() {
        String m = info.mode;
        if (m.equals("M")) return "◎ Av   ≡ Tv";
        if (m.equals("A")) return "≡ Ev   ◎ Av";
        if (m.equals("S")) return "≡ Ev   ◎ Tv";
        return "≡ Ev";
    }

    /** a setting on the edges: its drawing in a box when there is one, else its text in a box */
    private void icon(Canvas c, String kind, String raw, String text, float x, float y, boolean alignRight) {
        if (raw == null || !Glyphs.hasDrawing(kind, raw)) { boxed(c, text, x, y, alignRight); return; }
        float s = 46, cx = alignRight ? x - s * SCALE_X / 2 - 2 : x + s * SCALE_X / 2 + 2;
        glyph(c, kind, raw, cx, y - 6, s, 0xffffffff);
    }

    /** a drawing, narrowed like the text so it is not stretched on the wide panel */
    private void glyph(Canvas c, String kind, String v, float x, float y, float s, int color) {
        c.save();
        c.scale(SCALE_X, 1, x, y);
        line.setColor(color);
        line.setStrokeWidth(2);
        Glyphs.draw(c, kind, v, x, y, s, line, fill);
        line.setColor(0xffffffff);
        c.restore();
    }

    private void boxed(Canvas c, String s, float x, float y, boolean alignRight) {
        if (s == null || s.isEmpty()) return;
        text.setTextSize(24);
        float tw = text.measureText(s);
        float l = alignRight ? x - tw - 8 : x, r = l + tw + 8;
        line.setStrokeWidth(1.5f);
        c.drawRect(l, y - 24, r, y + 7, line);
        c.drawText(s, l + 4, y, text);
    }

    /** "for viewfinder": an information panel instead of the picture */
    private void drawPanel(Canvas c, int w, int h) {
        c.drawColor(0xff000000);
        float lw = w * 0.62f;
        big.setTextSize(54);
        c.drawText(info.mode, 24, 96, big);
        c.drawText(info.shutter, lw * 0.32f, 96, big);
        big.setTextAlign(Paint.Align.RIGHT);
        c.drawText(info.aperture, lw - 10, 96, big);
        big.setTextAlign(Paint.Align.LEFT);
        // exposure scale −5 … +5 with the compensation mark
        float sx = 24, ex = lw * 0.70f, sy = 136;
        line.setStrokeWidth(2);
        c.drawLine(sx, sy, ex, sy, line);
        text.setTextSize(19);
        for (int v = -5; v <= 5; v++) {
            float x = sx + (ex - sx) * (v + 5) / 10f;
            c.drawLine(x, sy - 6, x, sy, line);
            text.setTextAlign(Paint.Align.CENTER);
            c.drawText(String.valueOf(Math.abs(v)), x, sy + 22, text);
        }
        float mx = sx + (ex - sx) * (Math.max(-5, Math.min(5, info.evValue)) + 5) / 10f;
        fill.setColor(0xffff8a3d);
        c.drawCircle(mx, sy - 12, 5, fill);
        text.setTextAlign(Paint.Align.LEFT);
        text.setTextSize(32);
        c.drawText(info.ev, ex + 14, sy + 6, text);
        text.setTextSize(26);
        c.drawText("ISO", lw * 0.55f, 200, text);
        big.setTextSize(44);
        c.drawText(info.iso, lw * 0.55f, 246, big);
        // status line
        text.setTextSize(23);
        String shots = info.shotsLeft < 0 ? "" : "▭ " + info.shotsLeft;
        c.drawText(shots + "   " + info.aspect + " " + info.size + " " + info.quality, 24, 32, text);
        if (info.battery >= 0) c.drawText(info.battery + "%", 24, h - 18, text);
        // settings grid on the right
        String[] cells = { info.drive, info.metering, info.afMode, info.wb + (info.wbShift.isEmpty() ? "" : " " + info.wbShift), info.area, info.dro, info.effect, info.aspect };
        float gx = lw + 10, cw = (w - gx - 8) / 2f, ch = (h - 20) / 4f;
        line.setStrokeWidth(1);
        line.setColor(0xff555555);
        for (int i = 0; i < cells.length; i++) {
            float x = gx + (i % 2) * cw, y = 10 + (i / 2) * ch;
            c.drawRect(x, y, x + cw, y + ch, line);
            text.setTextAlign(Paint.Align.CENTER);
            text.setTextSize(23);
            c.drawText(cells[i] == null ? "" : cells[i], x + cw / 2, y + ch / 2 + 9, text);
        }
        line.setColor(0xffffffff);
        text.setTextAlign(Paint.Align.LEFT);
    }

    /**
     * a settings strip like the camera's: the setting's name and the selected value's full Korean name on top, the
     * values side by side below (drawings where there are some), the current one highlighted
     */
    private void drawPopup(Canvas c, int w, int h) {
        String kind = popKind;
        float ph = 128, top = h - ph - 58;
        fill.setColor(0xe0101010);
        c.drawRect(0, top, w, top + ph, fill);
        String sel = popIndex < popItems.length ? Glyphs.name(kind, popItems[popIndex]) : "";
        small.setColor(0xffaaaaaa);
        c.drawText(Glyphs.title(kind), 16, top + 28, small);
        small.setColor(0xffffffff);
        small.setTextAlign(Paint.Align.CENTER);
        small.setTextSize(25);
        c.drawText(sel, w / 2f, top + 30, small);
        small.setTextSize(20);
        small.setTextAlign(Paint.Align.LEFT);
        text.setTextSize(27);
        text.setTypeface(small.getTypeface());
        float widest = 56 * SCALE_X;
        for (String v : popItems) if (!Glyphs.hasDrawing(kind, v)) widest = Math.max(widest, text.measureText(Glyphs.label(kind, v)));
        float cell = Math.max(72, widest + 26);
        float start = w / 2f - cell / 2 - popIndex * cell, mid = top + 86;
        for (int i = 0; i < popItems.length; i++) {
            float x = start + i * cell;
            if (x + cell < 0 || x > w) continue;
            boolean on = i == popIndex;
            int color = on ? 0xff000000 : 0xffffffff;
            if (on) {
                fill.setColor(0xffff8a3d);
                c.drawRect(x + 3, top + 46, x + cell - 3, top + ph - 8, fill);
            }
            if (Glyphs.hasDrawing(kind, popItems[i])) glyph(c, kind, popItems[i], x + cell / 2, mid, 52, color);
            else {
                text.setColor(color);
                text.setTextAlign(Paint.Align.CENTER);
                c.drawText(Glyphs.label(kind, popItems[i]), x + cell / 2, mid + 10, text);
            }
        }
        text.setTypeface(null);
        text.setColor(0xffffffff);
        text.setTextAlign(Paint.Align.LEFT);
    }
}
