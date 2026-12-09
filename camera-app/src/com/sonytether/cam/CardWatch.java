package com.sonytether.cam;

import android.os.Environment;

import java.io.File;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;

/**
 * A second way to notice new shots: looks at the newest DCIM folders every two seconds. The store callback is the normal
 * path; this catches the shots it misses (seen on the a6500: files on the card, no callback). A file counts once its size
 * has held still for three looks, so a shot still being written, or one the callback is about to report, is left alone.
 */
final class CardWatch {
    private final TetherActivity app;
    private final Set<String> known = new HashSet<String>();
    private final Map<String, long[]> pending = new HashMap<String, long[]>(); // name -> {size, looks}
    private volatile boolean running;
    private Thread thread;

    CardWatch(TetherActivity app) { this.app = app; }

    synchronized void known(String name) { known.add(name); pending.remove(name); }

    void start() {
        running = true;
        thread = new Thread(new Runnable() {
            public void run() {
                look(true);                                       // what is on the card now is not new
                while (running) {
                    try { Thread.sleep(2000); } catch (InterruptedException e) { if (!running) return; }
                    try { look(false); } catch (Throwable t) { Log.e("watch", t); }
                }
            }
        }, "cardwatch");
        thread.start();
    }

    void stop() {
        running = false;
        if (thread != null) thread.interrupt();
    }

    /** a look right away, logged — after a shutter press that got no callback */
    void scanNow() {
        new Thread(new Runnable() {
            public void run() {
                int n = look(false);
                Log.i("watch: " + n + " files in the newest folder, " + pending.size() + " not yet reported");
            }
        }, "cardwatch-now").start();
    }

    private synchronized int look(boolean baseline) {
        File dcim = new File(Environment.getExternalStorageDirectory(), "DCIM");
        String[] dirs = dcim.list();
        if (dirs == null) return 0;
        java.util.Arrays.sort(dirs);
        int seen = 0;
        for (int d = Math.max(0, dirs.length - 2); d < dirs.length; d++) {   // the folder may roll over mid-session
            File dir = new File(dcim, dirs[d]);
            String[] files = dir.list();
            if (files == null) continue;
            for (String f : files) {
                String u = f.toUpperCase();
                if (!u.endsWith(".JPG") && !u.endsWith(".ARW")) continue;
                seen++;
                String name = f.substring(0, f.length() - 4);
                if (baseline) { known.add(name); continue; }
                if (known.contains(name)) continue;
                long size = new File(dir, f).length();
                long[] p = pending.get(name);
                if (p == null || p[0] != size) { pending.put(name, new long[] { size, 1 }); continue; }
                if (++p[1] < 3) continue;
                known.add(name);
                pending.remove(name);
                app.announce("DCIM/" + dirs[d] + "/", name, "watch");
                app.watchFound();
            }
        }
        return seen;
    }
}
