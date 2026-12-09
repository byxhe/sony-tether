package com.sonytether.cam;

import android.hardware.Camera;
import android.os.Handler;

import com.sony.scalar.hardware.CameraEx;

/**
 * Multi-shot jobs that run on the camera, so they keep going if the phone drops: self-timer, interval, exposure
 * bracketing (stepping exposure compensation and restoring it afterwards). Main thread only.
 */
final class Jobs {
    interface Shooter {
        /** autofocus (unless {@code af} is false) and take one picture; false if the camera is busy */
        boolean shoot(boolean af);
        CameraEx camera();
    }

    private final Handler main;
    private final Shooter shooter;
    private String kind;              // null when idle
    private int done, total;
    private long intervalMs;
    private int[] evSteps;
    private int evRestore;
    private boolean waitingForStore;

    Jobs(Handler main, Shooter shooter) { this.main = main; this.shooter = shooter; }

    boolean busy() { return kind != null; }

    String state() {
        return "{\"type\":\"job\",\"kind\":" + (kind == null ? "null" : Events.q(kind)) + ",\"done\":" + done + ",\"total\":" + total
            + ",\"intervalMs\":" + intervalMs + "}";
    }

    private void publish() { Events.post(state()); }

    // ------------------------------------------------------------ self-timer
    void timer(final int seconds) {
        stop();
        kind = "timer";
        done = 0;
        total = seconds;
        publish();
        main.postDelayed(timerTick, 1000);
    }

    private final Runnable timerTick = new Runnable() {
        public void run() {
            if (!"timer".equals(kind)) return;
            done++;
            if (done < total) { publish(); main.postDelayed(this, 1000); return; }
            Log.notice(Ko.TIMER_FIRED);
            finish();
            shooter.shoot(true);
        }
    };

    // ------------------------------------------------------------ interval
    void interval(int count, int seconds) {
        stop();
        kind = "interval";
        done = 0;
        total = count;
        intervalMs = Math.max(1000L, seconds * 1000L);
        Log.notice(String.format(Ko.INTERVAL_STARTED, seconds, count));
        publish();
        main.post(intervalTick);
    }

    private final Runnable intervalTick = new Runnable() {
        public void run() {
            if (!"interval".equals(kind)) return;
            if (shooter.shoot(done == 0)) {          // focus once, then keep it
                done++;
                publish();
            }
            if (done >= total) { Log.notice(Ko.JOB_DONE); finish(); return; }
            main.postDelayed(this, intervalMs);
        }
    };

    // ------------------------------------------------------------ exposure bracketing
    /** {@code count} shots centred on the current compensation, {@code step} compensation indices apart */
    void bracket(int count, int step) {
        stop();
        CameraEx cx = shooter.camera();
        if (cx == null) return;
        Camera.Parameters p = cx.getNormalCamera().getParameters();
        int ev = p.getExposureCompensation(), min = p.getMinExposureCompensation(), max = p.getMaxExposureCompensation();
        evRestore = ev;
        evSteps = new int[count];
        int half = count / 2;
        for (int i = 0; i < count; i++) evSteps[i] = Math.max(min, Math.min(max, ev + (i - half) * step));
        kind = "bracket";
        done = 0;
        total = count;
        Log.notice(String.format(Ko.BRACKET_STARTED, count));
        publish();
        main.post(bracketNext);
    }

    private final Runnable bracketNext = new Runnable() {
        public void run() {
            if (!"bracket".equals(kind)) return;
            if (done >= total) { setEv(evRestore); Log.notice(Ko.JOB_DONE); finish(); return; }
            setEv(evSteps[done]);
            if (!shooter.shoot(done == 0)) { main.postDelayed(this, 300); return; }
            waitingForStore = true;
            main.postDelayed(storeTimeout, 6000);
        }
    };

    private final Runnable storeTimeout = new Runnable() {
        public void run() { if (waitingForStore) onStored(); }
    };

    /** the camera stored a picture: move the bracket on */
    void onStored() {
        if (!"bracket".equals(kind) || !waitingForStore) return;
        waitingForStore = false;
        main.removeCallbacks(storeTimeout);
        done++;
        publish();
        main.postDelayed(bracketNext, 150);
    }

    private void setEv(int ev) {
        try {
            Camera cam = shooter.camera().getNormalCamera();
            Camera.Parameters p = cam.getParameters();
            p.setExposureCompensation(ev);
            cam.setParameters(p);
        } catch (Throwable t) { Log.e("bracket ev " + ev, t); }
    }

    // ------------------------------------------------------------ stop
    void stop() {
        if (kind == null) return;
        boolean wasBracket = "bracket".equals(kind);
        main.removeCallbacks(timerTick);
        main.removeCallbacks(intervalTick);
        main.removeCallbacks(bracketNext);
        main.removeCallbacks(storeTimeout);
        waitingForStore = false;
        if (wasBracket) setEv(evRestore);
        Log.notice(Ko.JOB_STOPPED);
        finish();
    }

    private void finish() {
        kind = null;
        publish();
    }
}
