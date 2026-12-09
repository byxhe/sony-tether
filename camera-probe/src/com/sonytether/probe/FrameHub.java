package com.sonytether.probe;

/** The newest JPEG frame from whichever probe is running, plus per-second counters. */
final class FrameHub {
    private static final Object lock = new Object();
    private static byte[] latest;
    private static int seq;
    private static String source = "-";
    private static int windowFrames;
    private static long windowStart = System.currentTimeMillis();
    private static float fps;

    static void publish(byte[] jpeg, String from) {
        synchronized (lock) {
            latest = jpeg;
            seq++;
            source = from;
            windowFrames++;
            long now = System.currentTimeMillis();
            if (now - windowStart >= 2000) {
                fps = windowFrames * 1000f / (now - windowStart);
                windowFrames = 0;
                windowStart = now;
            }
            lock.notifyAll();
        }
    }

    /** wait for a frame newer than {@code afterSeq}; returns {seq, bytes} or null on timeout */
    static Object[] next(int afterSeq, long timeoutMs) throws InterruptedException {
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

    static byte[] latest() { synchronized (lock) { return latest; } }

    static String status() {
        synchronized (lock) {
            return String.format("frames=%d fps=%.1f last=%s size=%d", seq, fps, source, latest == null ? 0 : latest.length);
        }
    }

    static boolean isJpeg(byte[] b) { return b != null && b.length > 4 && (b[0] & 0xff) == 0xff && (b[1] & 0xff) == 0xd8; }
}
