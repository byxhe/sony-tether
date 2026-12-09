package com.sonytether.cam;

import android.content.Context;

import com.voxivoid.recipelab.NativeBackup;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.ObjectInputStream;
import java.io.ObjectOutputStream;
import java.util.HashMap;

/**
 * Read-only scan of the camera's settings store (group 0x0107, where the A6000 keeps FINDER/MONITOR at 0x010708e0),
 * to find the slot behind the a6500's FINDER/MONITOR menu: scan, change the menu, scan again, and every slot that
 * changed goes to the log. Never writes a slot. The snapshot is kept in the app's internal storage, not on the card.
 */
final class SettingScan {
    private SettingScan() {}

    static final int FROM = 0x01070000, TO = 0x01072000;
    private static volatile boolean busy;

    static void run(final Context ctx) {
        if (busy) return;
        busy = true;
        new Thread(new Runnable() {
            public void run() {
                try { scan(ctx); } catch (Throwable t) { Log.e("setting scan", t); } finally { busy = false; }
            }
        }, "setting-scan").start();
    }

    @SuppressWarnings("unchecked")
    private static void scan(Context ctx) throws Exception {
        long t0 = System.currentTimeMillis();
        Log.notice(Ko.SCAN_RUNNING);
        HashMap<Integer, String> now = new HashMap<Integer, String>();
        for (int id = FROM; id < TO; id++) {
            try {
                byte[] b = NativeBackup.read(id);
                if (b != null) now.put(id, hex(b));
            } catch (Throwable t) { /* no slot */ }
        }
        Log.i("scan: " + now.size() + " slots in " + (System.currentTimeMillis() - t0) + " ms; 0x010708e0 = " + now.get(0x010708e0));
        File f = new File(ctx.getFilesDir(), "settings-snapshot");
        if (f.exists()) {
            HashMap<Integer, String> before;
            ObjectInputStream in = new ObjectInputStream(new FileInputStream(f));
            try { before = (HashMap<Integer, String>) in.readObject(); } finally { in.close(); }
            int n = 0;
            for (Integer id : now.keySet()) {
                String a = before.get(id), b = now.get(id);
                if (b.equals(a)) continue;
                if (n++ < 120) Log.i("scan: changed 0x" + Integer.toHexString(id) + " " + a + " -> " + b);
            }
            Log.i("scan: " + n + " slots changed since the last scan");
            Log.notice(String.format(Ko.SCAN_DONE, n));
        } else Log.notice(String.format(Ko.SCAN_DONE, 0));
        ObjectOutputStream out = new ObjectOutputStream(new FileOutputStream(f));
        try { out.writeObject(now); } finally { out.close(); }
    }

    private static String hex(byte[] b) {
        StringBuilder s = new StringBuilder();
        for (int i = 0; i < b.length && i < 24; i++) s.append(String.format("%02x", b[i] & 0xff));
        if (b.length > 24) s.append("…(").append(b.length).append(')');
        return s.toString();
    }
}
