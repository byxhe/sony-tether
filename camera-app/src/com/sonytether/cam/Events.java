package com.sonytether.cam;

import java.util.ArrayList;
import java.util.List;

/**
 * Event lines (JSON, one per line) fanned out to every connected /events client. Each line carries its "seq"; a phone
 * that lost the stream reconnects with the last seq it saw (and this run's "boot" id) and gets what it missed from the
 * backlog, so a shot taken while it was cut off still reaches it as a shot, not as a stray card file.
 */
final class Events {
    /** tells one run of the app from the next: seq starts over with it */
    static final String BOOT = Long.toHexString(System.currentTimeMillis() ^ System.nanoTime());

    private static final Object lock = new Object();
    private static final List<String> backlog = new ArrayList<String>();
    private static long seq;

    static void post(String json) {
        synchronized (lock) {
            seq++;
            backlog.add("{\"seq\":" + seq + "," + json.substring(1));
            if (backlog.size() > 50) backlog.remove(0);
            lock.notifyAll();
        }
    }

    static long current() { synchronized (lock) { return seq; } }

    /** where a reconnecting phone resumes: after the seq it last saw, as far back as the backlog reaches */
    static long resumeFrom(long after) {
        synchronized (lock) { return Math.max(after, seq - backlog.size()); }
    }

    /** lines posted after {@code after}; waits up to {@code timeoutMs}; returns {newSeq, List<String>} */
    static Object[] since(long after, long timeoutMs) throws InterruptedException {
        long until = System.currentTimeMillis() + timeoutMs;
        synchronized (lock) {
            while (seq == after) {
                long left = until - System.currentTimeMillis();
                if (left <= 0) return new Object[] { seq, new ArrayList<String>() };
                lock.wait(left);
            }
            int n = (int) Math.min(backlog.size(), seq - after);
            return new Object[] { seq, new ArrayList<String>(backlog.subList(backlog.size() - n, backlog.size())) };
        }
    }

    static String q(String s) {
        return "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"") + "\"";
    }
}
