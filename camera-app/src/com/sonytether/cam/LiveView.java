package com.sonytether.cam;

import com.sony.scalar.hardware.DeviceBuffer;
import com.sony.scalar.hardware.DeviceMemory;
import com.sony.scalar.hardware.YUVPlaneExtractor;

/**
 * Hardware-encoded live view JPEGs from YUVPlaneExtractor. Only the default (empty) options work on the a6500:
 * 640x424 at roughly 20-25 fps. Runs only while at least one client is watching.
 */
final class LiveView implements Runnable {
    private final Object lock = new Object();
    private byte[] latest;
    private int seq;
    private int viewers;
    private Thread thread;
    private volatile boolean paused;

    /** a viewer arrives; starts extraction if it is the first */
    void attach() {
        synchronized (lock) {
            viewers++;
            if (thread == null) { thread = new Thread(this, "liveview"); thread.start(); }
        }
    }

    void detach() { synchronized (lock) { viewers = Math.max(0, viewers - 1); } }

    int viewers() { synchronized (lock) { return viewers; } }

    /** stop pulling frames while the camera captures or the activity is paused */
    void setPaused(boolean p) { paused = p; }

    /** wait for a frame newer than {@code afterSeq}; returns {seq, bytes} or null on timeout */
    Object[] next(int afterSeq, long timeoutMs) throws InterruptedException {
        long until = System.currentTimeMillis() + timeoutMs;
        synchronized (lock) {
            while (seq == afterSeq || latest == null) {
                long left = until - System.currentTimeMillis();
                if (left <= 0) return null;
                lock.wait(left);
            }
            return new Object[] { seq, latest };
        }
    }

    public void run() {
        YUVPlaneExtractor ex = null;
        long idleSince = 0;
        try {
            while (true) {
                synchronized (lock) {
                    if (viewers == 0) {
                        if (idleSince == 0) idleSince = System.currentTimeMillis();
                        else if (System.currentTimeMillis() - idleSince > 3000) { thread = null; break; }
                    } else idleSince = 0;
                }
                if (paused) { ex = stop(ex); sleep(50); continue; }
                if (ex == null) {
                    try {
                        ex = new YUVPlaneExtractor();
                        ex.startExtracting(new YUVPlaneExtractor.Options());
                        Log.i("liveview: started");
                    } catch (Throwable t) { Log.e("liveview start", t); ex = stop(ex); sleep(500); continue; }
                }
                DeviceMemory[] arr;
                try { arr = ex.getEncodedData(1); }
                catch (Throwable t) { Log.e("liveview get", t); ex = stop(ex); sleep(300); continue; }
                if (arr == null || arr.length == 0) { sleep(10); continue; }
                for (DeviceMemory m : arr) {
                    try {
                        if (m instanceof DeviceBuffer) {
                            DeviceBuffer d = (DeviceBuffer) m;
                            byte[] b = new byte[d.getSize()];
                            d.read(b);
                            if (b.length > 2 && (b[0] & 0xff) == 0xff && (b[1] & 0xff) == 0xd8) {
                                synchronized (lock) { latest = b; seq++; lock.notifyAll(); }
                            }
                        }
                    } catch (Throwable t) { Log.e("liveview read", t); }
                    try { m.release(); } catch (Throwable t) {}
                }
            }
        } finally {
            stop(ex);
            Log.i("liveview: stopped");
        }
    }

    private static YUVPlaneExtractor stop(YUVPlaneExtractor ex) {
        if (ex == null) return null;
        try { ex.stopExtracting(); } catch (Throwable t) {}
        try { ex.release(); } catch (Throwable t) {}
        return null;
    }

    private static void sleep(long ms) { try { Thread.sleep(ms); } catch (InterruptedException e) {} }
}
