package com.sonytether.cam;

import java.io.File;
import java.io.FileOutputStream;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.LinkedList;

/**
 * Log to memory (for the screen) and to a file in the app's own internal storage, line by line, so a native crash
 * still leaves a trail; GET /log serves it. Never on the memory card: the camera's firmware writes the card through
 * its own file system code, and the app writing there too cross-linked the card (the old TETHCAM/LOG.TXT filled with
 * JPEG data). The app only ever reads the card.
 */
final class Log {
    interface Sink { void onLine(); }

    private static final int KEEP = 500;
    private static final LinkedList<String> lines = new LinkedList<String>();
    private static final SimpleDateFormat TS = new SimpleDateFormat("HH:mm:ss.SSS");
    private static Sink sink;

    private static volatile File dir; // set by the activity: its internal files directory
    // The app's storage on the a6500 is tiny and shared (about 70 KB were free once the log had grown): two halves of
    // 512 KB filled it and every write after that failed. Now 96 KB each, and below RESERVE free the log stops
    // writing to keep room for the clean-up queue (the screen and the phone still get the lines from memory).
    private static final long MAX = 96 * 1024; // then LOG.TXT becomes LOG.OLD and starts over
    private static final long RESERVE = 48 * 1024;

    static void init(File filesDir) { dir = filesDir; }

    static File dir() { return dir; }

    static File file() { File d = dir; return d == null ? null : new File(d, "LOG.TXT"); }

    static void setSink(Sink s) { sink = s; }

    private static volatile String notice = Ko.READY;

    /** a short Korean line for the camera screen's status bar; also goes to the detailed log */
    static void notice(String ko) {
        notice = ko;
        i("* " + ko);
    }

    static String lastNotice() { return notice; }

    /** lines that could not be written (a full internal storage lost whole sessions and the clean-up queue), and why */
    static volatile int writeFailures, skipped;
    static volatile String lastWriteError = "";

    static void i(String msg) {
        String line = TS.format(new Date()) + " " + msg;
        synchronized (lines) {
            lines.add(line);
            while (lines.size() > KEEP) lines.removeFirst();
        }
        synchronized (Log.class) {
            if (!append(line)) {
                makeRoom();
                if (!append(line)) writeFailures++;
            }
        }
        Sink s = sink;
        if (s != null) s.onLine();
    }

    private static boolean append(String line) {
        try {
            File f = file();
            if (f == null) throw new IllegalStateException("no log dir yet");
            long free = free();
            if (free >= 0 && free < RESERVE) {
                new File(f.getParentFile(), "LOG.OLD").delete();
                if (free() < RESERVE) { skipped++; return true; }    // kept in memory only
            }
            if (f.length() > MAX) {
                File old = new File(f.getParentFile(), "LOG.OLD");
                old.delete();                                    // renameTo does not always replace on this file system
                if (f.length() > 2 * MAX) f.delete();            // a log from the older 512 KB limit: not kept at all
                else f.renameTo(old);
            }
            FileOutputStream out = new FileOutputStream(f, true);
            try {
                out.write((line + "\n").getBytes("UTF-8"));
                out.getFD().sync();
            } finally { out.close(); }
            return true;
        } catch (Throwable t) {
            lastWriteError = String.valueOf(t);
            return false;
        }
    }

    /** bytes free in the app's internal storage (-1 unknown) */
    static long free() {
        try {
            File d = dir;
            if (d == null) return -1;
            android.os.StatFs s = new android.os.StatFs(d.getPath());
            return (long) s.getAvailableBlocks() * s.getBlockSize();
        } catch (Throwable t) { return -1; }
    }

    static long total() {
        try {
            android.os.StatFs s = new android.os.StatFs(dir.getPath());
            return (long) s.getBlockCount() * s.getBlockSize();
        } catch (Throwable t) { return -1; }
    }

    /**
     * What takes the storage: every file under the app's data directory (files, cache, shared prefs, databases …)
     * with its size, largest first, and the partition's other big directories. JSON for GET /files.
     */
    static String files() {
        StringBuilder b = new StringBuilder("{\"free\":").append(free()).append(",\"total\":").append(total()).append(",\"app\":[");
        java.util.List<Object[]> all = new java.util.ArrayList<Object[]>();
        File d = dir;
        if (d != null) walk(d.getParentFile(), all, 0);
        java.util.Collections.sort(all, new java.util.Comparator<Object[]>() {
            public int compare(Object[] a, Object[] c) { return Long.valueOf((Long) c[1]).compareTo((Long) a[1]); }
        });
        long sum = 0;
        for (int i = 0; i < all.size(); i++) {
            sum += (Long) all.get(i)[1];
            if (i < 60) b.append(i > 0 ? "," : "").append("{\"path\":").append(Events.q((String) all.get(i)[0])).append(",\"size\":").append(all.get(i)[1]).append('}');
        }
        b.append("],\"appTotal\":").append(sum).append(",\"appFiles\":").append(all.size());
        // the rest of the same partition, one level down from /data, as far as the app may look
        b.append(",\"data\":[");
        File[] top = d == null ? null : new File("/data").listFiles();
        int n = 0;
        if (top != null) for (File t : top) {
            java.util.List<Object[]> sub = new java.util.ArrayList<Object[]>();
            walk(t, sub, 0);
            long s = 0;
            for (Object[] o : sub) s += (Long) o[1];
            b.append(n++ > 0 ? "," : "").append("{\"path\":").append(Events.q(t.getPath())).append(",\"size\":").append(s)
                .append(",\"readable\":").append(t.canRead()).append('}');
        }
        return b.append("]}").toString();
    }

    private static void walk(File f, java.util.List<Object[]> out, int depth) {
        if (f == null || depth > 6) return;
        File[] kids = f.isDirectory() ? f.listFiles() : null;
        if (kids == null) { if (f.isFile()) out.add(new Object[] { f.getPath(), f.length() }); return; }
        for (File k : kids) walk(k, out, depth + 1);
    }

    /** a write failed: drop what can go (the old log half, the settings scan's snapshot) so the next one fits */
    static void makeRoom() {
        File d = dir;
        if (d == null) return;
        new File(d, "LOG.OLD").delete();
        new File(d, "settings-snapshot").delete();
    }

    /** one line for /status and the top of /log */
    static String health() {
        return "{\"free\":" + free() + ",\"total\":" + total() + ",\"logFailures\":" + writeFailures + ",\"logSkipped\":" + skipped + ",\"logError\":" + Events.q(lastWriteError)
            + ",\"cleanQueue\":" + CardCleaner.count() + ",\"cleanStuck\":" + CardCleaner.stuck() + "}";
    }

    static void e(String what, Throwable t) {
        StringWriter sw = new StringWriter();
        t.printStackTrace(new PrintWriter(sw));
        String[] st = sw.toString().split("\n");
        StringBuilder b = new StringBuilder(what).append(": ").append(t);
        for (int k = 1; k < st.length && k < 5; k++) b.append("\n    ").append(st[k].trim());
        i(b.toString());
    }

    static String tail(int n) {
        StringBuilder b = new StringBuilder();
        synchronized (lines) {
            int skip = Math.max(0, lines.size() - n), k = 0;
            for (String l : lines) if (k++ >= skip) b.append(l).append('\n');
        }
        return b.toString();
    }

    static String all() { return tail(KEEP); }

    static void saveFile(String name, byte[] data) {
        try {
            File d = dir();
            if (d == null) return;
            FileOutputStream out = new FileOutputStream(new File(d, name));
            out.write(data);
            out.close();
            i("saved " + name + " (" + data.length + " bytes)");
        } catch (Throwable t) { e("save " + name, t); }
    }

    static String hex(byte[] b, int n) {
        StringBuilder s = new StringBuilder();
        for (int k = 0; k < Math.min(n, b.length); k++) s.append(String.format("%02x", b[k] & 0xff));
        return s.toString();
    }
}
