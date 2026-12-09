package com.sonytether.cam;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.view.View;

/**
 * What the firmware draws over live view and an app has to draw itself: the rule-of-thirds grid and the focus box
 * (white while focusing, green when focus is locked, red when it failed).
 */
final class OverlayView extends View {
    static final int AF_NONE = 0, AF_BUSY = 1, AF_OK = 2, AF_FAIL = 3;

    private final Paint grid = new Paint(), box = new Paint();
    private boolean showGrid;
    private int af = AF_NONE;
    private float fx = 0.5f, fy = 0.5f;          // focus point, 0..1 across the screen

    OverlayView(Context c) {
        super(c);
        grid.setColor(0x99ffffff);
        grid.setStrokeWidth(1);
        box.setStyle(Paint.Style.STROKE);
        box.setStrokeWidth(3);
    }

    void setGrid(boolean on) { showGrid = on; invalidate(); }

    boolean grid() { return showGrid; }

    void setFocusPoint(float x, float y) { fx = x; fy = y; invalidate(); }

    void setAf(int state) { af = state; invalidate(); }

    @Override
    protected void onDraw(Canvas c) {
        int w = getWidth(), h = getHeight();
        if (showGrid) {
            for (int k = 1; k <= 2; k++) {
                c.drawLine(w * k / 3f, 0, w * k / 3f, h, grid);
                c.drawLine(0, h * k / 3f, w, h * k / 3f, grid);
            }
        }
        {   // the focus frame is always there, as on the camera: thin when idle, coloured while focusing
            box.setStrokeWidth(af == AF_NONE ? 2 : 3);
            box.setColor(af == AF_OK ? 0xff4cff6a : af == AF_FAIL ? 0xffff4c4c : af == AF_BUSY ? 0xffffffff : 0xc0ffffff);
            float s = Math.min(w, h) * 0.09f, cx = fx * w, cy = fy * h;
            // corner brackets, like the camera's own focus frame
            float l = cx - s, t = cy - s, r = cx + s, b = cy + s, k = s * 0.45f;
            c.drawLine(l, t, l + k, t, box); c.drawLine(l, t, l, t + k, box);
            c.drawLine(r, t, r - k, t, box); c.drawLine(r, t, r, t + k, box);
            c.drawLine(l, b, l + k, b, box); c.drawLine(l, b, l, b - k, box);
            c.drawLine(r, b, r - k, b, box); c.drawLine(r, b, r, b - k, box);
        }
    }
}
