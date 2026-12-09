package com.sonytether.cam;

import android.content.ContentResolver;
import android.database.Cursor;
import android.os.Environment;

import com.sony.scalar.provider.AvindexStore;

import java.io.File;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Deletes a shot from the card once the phone holds its original — through the camera's own image database
 * (AvindexStore), so playback and the database stay consistent; deleting the file alone would leave a stale entry.
 * The database keeps JPG and ARW as one shot and can only delete both, so a shot with a RAW is left alone.
 *
 * The database will not delete while the app holds the camera open: the call waits until the camera is released, and
 * while it waits the camera stops reporting stored pictures (seen on the a6500: shots on the card, no store callback).
 * So the phone's requests are only checked and queued here (in CLEAN.TXT in the app's internal storage, to survive a power-off), and run by
 * [flush] while the camera is closed: when the app leaves the screen, before it opens the camera again, and when the
 * camera has been idle a while (the app then closes and reopens it for a moment, see TetherActivity.idleClean).
 */
final class CardCleaner {
    private static final Pattern DCF = Pattern.compile("^DCIM/(\\d{3})[A-Z0-9_]{5}/[A-Z_]{3,4}(\\d{4,5})\\.(JPG|ARW)$", Pattern.CASE_INSENSITIVE);

    /** a queue line from the user's own delete in the app: the whole shot goes, its RAW too */
    private static final String USER = " U";

    /** deletions the user asked for: the idle clean-up runs them after a short pause instead of the usual wait */
    static volatile boolean urgent;

    /**
     * The playback database still lists shots whose files are gone ("표시할 수 없습니다") until it is told to look at the
     * card again: once per run (older runs left such entries) and after every batch of deletions.
     */
    static volatile boolean dbDirty = true;

    private static void updateDatabase(ContentResolver resolver) {
        long t0 = System.currentTimeMillis();
        try {
            String[] ids = AvindexStore.getExternalMediaIds();
            if (ids == null || ids.length == 0) { Log.i("clean: no card media id"); return; }
            boolean ok = AvindexStore.Images.waitAndUpdateDatabase(resolver, ids[0]);
            dbDirty = false;
            Log.i("clean: image database updated (" + ok + ") in " + (System.currentTimeMillis() - t0) + " ms");
        } catch (Throwable t) { Log.e("clean: database update", t); }
    }

    private CardCleaner() {}

    /** shots waiting in the queue, and when the last one joined it */
    static volatile int pending = -1;
    static volatile long lastQueued;

    /** in the app's internal storage, never on the card (see Log) */
    private static File queueFile() { return new File(Log.dir(), "CLEAN.TXT"); }

    /** the phone's request: checked now, deleted at the next [flush]. JSON as for [delete], {"deleted":true,"queued":true} when queued */
    private static final Object QUEUE = new Object(); // guards CLEAN.TXT only: a slow deletion never blocks the phone's requests

    static String queue(String rel, long expectSize, boolean user) {
        if (rel == null || rel.contains("..")) return "{\"error\":\"bad path\"}";
        if (!DCF.matcher(rel).matches()) return "{\"error\":" + Events.q("not a DCF still: " + rel) + "}";
        if (!user && !rel.toUpperCase().endsWith(".JPG")) return "{\"skipped\":\"raw\"}";
        File f = new File(Environment.getExternalStorageDirectory(), rel);
        if (!f.isFile()) return "{\"skipped\":\"missing\"}";
        if (f.length() != expectSize) {
            Log.i("clean: " + rel + " size " + f.length() + " != phone's " + expectSize + ", kept");
            return "{\"skipped\":\"size\"}";
        }
        if (!user && new File(f.getParentFile(), f.getName().substring(0, f.getName().length() - 4) + ".ARW").isFile()) return "{\"skipped\":\"raw\"}";
        synchronized (QUEUE) {
            java.util.List<String> q = read();
            String line = rel + " " + expectSize + (user ? USER : "");
            if (!q.contains(line)) {
                q.add(line);
                // the queue must really be on storage before the phone is told: a full storage once lost every request
                // while the phone, told "queued", never asked again
                if (!write(q) || !read().contains(line)) {
                    Log.makeRoom();
                    if (!write(q) || !read().contains(line)) {
                        Log.i("clean: " + rel + " could not be queued, free " + Log.free() + " bytes");
                        return "{\"error\":\"queue not saved (camera storage full?)\"}";
                    }
                }
                lastQueued = System.currentTimeMillis();
                if (user) urgent = true;
                Log.i("clean: " + rel + " queued (" + q.size() + " waiting for the camera to close)");
            }
        }
        return "{\"deleted\":true,\"queued\":true}";
    }

    /** how many are queued (CLEAN.TXT survives a power-off) */
    static int count() {
        synchronized (QUEUE) { pending = read().size(); return pending; }
    }

    /** a deletion that never came back: no more tries until the app starts again */
    private static volatile boolean stuck;

    static boolean stuck() { return stuck; }
    private static Thread running;

    /**
     * Run the queued deletions, only while the camera is closed (see the class note), on a thread of their own: the
     * caller waits at most [waitMs]. The image database once kept the app's start waiting for long; it must never
     * hold the screen again.
     */
    /** start the queued deletions (and the database update) on their own thread; null when there is nothing to do */
    static Thread start(final ContentResolver resolver) {
        if (stuck || (count() == 0 && !dbDirty)) return null;
        synchronized (CardCleaner.class) {
            if (running == null || !running.isAlive()) {
                running = new Thread(new Runnable() { public void run() { flushNow(resolver); } }, "clean");
                running.start();
            }
            return running;
        }
    }

    /** as [start], the caller waiting at most [waitMs] (the app leaving the screen) */
    static void flush(final ContentResolver resolver, long waitMs) {
        Thread t = start(resolver);
        if (t == null) return;
        try { t.join(waitMs); } catch (InterruptedException e) {}
        if (t.isAlive()) {
            stuck = true;
            Log.i("clean: still deleting after " + waitMs + " ms, the camera goes on; no more clean-ups this session");
        }
    }

    private static void flushNow(ContentResolver resolver) {
        java.util.List<String> q;
        synchronized (QUEUE) { q = read(); }
        if (q.isEmpty()) {
            if (dbDirty) updateDatabase(resolver);
            return;
        }
        long t0 = System.currentTimeMillis();
        int n = 0;
        java.util.List<String> done = new java.util.ArrayList<String>();
        for (String line : q) {
            String[] f = line.split(" ");
            if (f.length >= 2) {
                try {
                    if (delete(resolver, f[0], Long.parseLong(f[1]), f.length > 2).contains("\"deleted\"")) n++;
                } catch (Throwable t) { Log.e("clean flush", t); }
            }
            done.add(line);
            if (done.size() % 10 == 0) {                         // power cut midway: the next run skips what went
                synchronized (QUEUE) {
                    java.util.List<String> now = read();
                    now.removeAll(done);
                    write(now);
                }
            }
        }
        synchronized (QUEUE) {                                   // the phone may have queued more meanwhile
            java.util.List<String> now = read();
            now.removeAll(done);
            write(now);
        }
        if (n > 0 || dbDirty) updateDatabase(resolver);
        stuck = false;
        urgent = false;
        Log.i("clean: " + n + " of " + q.size() + " deleted in " + (System.currentTimeMillis() - t0) + " ms");
    }

    private static java.util.List<String> read() {
        java.util.List<String> out = new java.util.ArrayList<String>();
        File f = queueFile();
        if (!f.isFile()) return out;
        java.io.BufferedReader r = null;
        try {
            r = new java.io.BufferedReader(new java.io.FileReader(f));
            for (String l; (l = r.readLine()) != null; ) if (l.trim().length() > 0) out.add(l.trim());
        } catch (Throwable t) { Log.e("clean queue read", t); }
        finally { try { if (r != null) r.close(); } catch (Throwable t) {} }
        return out;
    }

    /** false when it could not be written whole */
    private static boolean write(java.util.List<String> q) {
        File f = queueFile();
        if (q.isEmpty()) { f.delete(); pending = 0; return true; }
        java.io.FileOutputStream w = null;
        try {
            StringBuilder b = new StringBuilder();
            for (String l : q) b.append(l).append('\n');
            w = new java.io.FileOutputStream(f);
            w.write(b.toString().getBytes("UTF-8"));
            w.getFD().sync();
            w.close();
            w = null;
            pending = q.size();
            return true;
        } catch (Throwable t) {
            Log.e("clean queue write", t);
            pending = read().size();
            return false;
        } finally { try { if (w != null) w.close(); } catch (Throwable t) {} }
    }

    /** JSON: {"deleted":true} or {"skipped":"raw"|"size"|"missing"|"protected"} or {"error":"…"} */
    static String delete(ContentResolver resolver, String rel, long expectSize, boolean user) {
        if (rel == null || rel.contains("..")) return "{\"error\":\"bad path\"}";
        Matcher m = DCF.matcher(rel);
        if (!m.matches()) return "{\"error\":" + Events.q("not a DCF still: " + rel) + "}";
        File f = new File(Environment.getExternalStorageDirectory(), rel);
        if (!f.isFile()) return "{\"skipped\":\"missing\"}";
        if (f.length() != expectSize) {
            Log.i("clean: " + rel + " size " + f.length() + " != phone's " + expectSize + ", kept");
            return "{\"skipped\":\"size\"}";
        }
        int folder = Integer.parseInt(m.group(1)), number = Integer.parseInt(m.group(2));
        Cursor c = null;
        try {
            c = resolver.query(AvindexStore.Images.Media.EXTERNAL_CONTENT_URI,
                new String[] { AvindexStore.Images.Media._ID, AvindexStore.Images.Media.EXIST_RAW, AvindexStore.Images.Media.DATA },
                AvindexStore.Images.Media.DCF_FOLDER_NUMBER + "=? AND " + AvindexStore.Images.Media.DCF_FILE_NUMBER + "=?",
                new String[] { String.valueOf(folder), String.valueOf(number) }, null);
            if (c == null || !c.moveToFirst()) return "{\"error\":\"not in the camera's image database\"}";
            long id = c.getLong(0);
            boolean raw = c.getInt(1) != 0;
            String data = c.getString(2);
            if (raw && !user) {
                Log.i("clean: " + rel + " has a RAW, kept");
                return "{\"skipped\":\"raw\"}";
            }
            boolean ok = AvindexStore.Images.Media.deleteImage(resolver, AvindexStore.Images.Media.EXTERNAL_CONTENT_URI, id);
            boolean gone = !f.exists();
            Log.i("clean: " + rel + " (id " + id + ", " + data + ") deleteImage=" + ok + ", file gone=" + gone);
            if (gone) return "{\"deleted\":true}";
            return ok ? "{\"error\":\"database entry removed but the file is still there\"}" : "{\"skipped\":\"protected\"}";
        } catch (Throwable t) {
            Log.e("clean " + rel, t);
            return "{\"error\":" + Events.q(String.valueOf(t)) + "}";
        } finally {
            if (c != null) c.close();
        }
    }
}
