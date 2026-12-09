package com.sonytether.slots;

import android.app.Activity;
import android.graphics.Color;
import android.os.Bundle;
import android.os.Environment;
import android.os.Handler;
import android.view.Gravity;
import android.view.KeyEvent;
import android.widget.TextView;

import com.sony.scalar.sysutil.ScalarInput;
import com.voxivoid.recipelab.NativeBackup;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileOutputStream;
import java.io.FileReader;
import java.io.PrintWriter;
import java.util.HashMap;
import java.util.Map;

/**
 * Finds the settings-store slots behind the camera's Copyright Info menu. Read-only: it never writes a slot.
 *
 *   ENTER  scan every slot: log those holding the marker text ZZRECIPE, and save a snapshot of all values
 *   DOWN   scan again and log every slot that changed since the snapshot
 *   MENU   quit
 *
 * Results go to TETHSLOT/LOG.TXT on the memory card (snapshot: TETHSLOT/SNAP.TXT).
 */
public class SlotActivity extends Activity {
    private static final byte[] MARKER = "ZZRECIPE".getBytes();
    private final Handler main = new Handler();
    private TextView text;
    private final StringBuilder screen = new StringBuilder();
    private volatile boolean busy;

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        text = new TextView(this);
        text.setTextColor(Color.WHITE);
        text.setBackgroundColor(Color.BLACK);
        text.setTextSize(13);
        text.setGravity(Gravity.TOP);
        text.setPadding(16, 12, 16, 12);
        setContentView(text);
        say("Slot finder 0.2 (read-only)\nENTER = scan + snapshot   DOWN = diff vs snapshot   MENU = quit\n"
            + "Snapshot on card: " + (snapFile().exists() ? "yes" : "no"));
    }

    private static File dir() { File d = new File(Environment.getExternalStorageDirectory(), "TETHSLOT"); d.mkdirs(); return d; }
    private static File snapFile() { return new File(dir(), "SNAP.TXT"); }

    private void say(final String line) {
        try {
            FileOutputStream out = new FileOutputStream(new File(dir(), "LOG.TXT"), true);
            out.write((line + "\n").getBytes("UTF-8"));
            out.getFD().sync();
            out.close();
        } catch (Throwable t) {}
        main.post(new Runnable() {
            public void run() {
                screen.append(line).append('\n');
                String s = screen.toString();
                String[] l = s.split("\n");
                StringBuilder tail = new StringBuilder();
                for (int i = Math.max(0, l.length - 26); i < l.length; i++) tail.append(l[i]).append('\n');
                text.setText(tail.toString());
            }
        });
    }

    @Override
    public boolean onKeyDown(int keyCode, KeyEvent e) {
        if (e.getRepeatCount() > 0) return true;
        switch (e.getScanCode()) {
            case ScalarInput.ISV_KEY_ENTER: run(false); return true;
            case ScalarInput.ISV_KEY_DOWN: run(true); return true;
            case ScalarInput.ISV_KEY_MENU: case ScalarInput.ISV_KEY_SK1: finish(); return true;
            default: return super.onKeyDown(keyCode, e);
        }
    }

    private void run(final boolean diff) {
        if (busy) return;
        busy = true;
        new Thread(new Runnable() {
            public void run() {
                try { if (diff) diff(); else scan(); }
                catch (Throwable t) { say("ERROR " + t); }
                busy = false;
            }
        }).start();
    }

    /** groups found by the last wide scan; null until then */
    private static int[][] found;

    /**
     * Every readable slot. Groups 0x000-0x3ff are probed at their first 0x40 ids (plus the groups known from the A6000
     * list); a group that answers is read on until 0x400 ids in a row are missing.
     */
    private Map<Integer, String> readAll() {
        Map<Integer, String> m = new HashMap<Integer, String>();
        long t0 = System.currentTimeMillis();
        if (found == null) {
            java.util.List<int[]> groups = new java.util.ArrayList<int[]>();
            java.util.Set<Integer> known = new java.util.HashSet<Integer>();
            for (int g : Ranges.GROUP) known.add(g);
            for (int g = 0; g < 0x400; g++) {
                boolean alive = known.contains(g);
                for (int lo = 0; lo < 0x40 && !alive; lo++) alive = readable(g << 16 | lo);
                if (alive) groups.add(new int[] { g });
                if (g % 128 == 0) say("  probing groups " + g + "/1024 (" + groups.size() + " alive)");
            }
            found = groups.toArray(new int[0][]);
            say(found.length + " groups answer");
        }
        for (int k = 0; k < found.length; k++) {
            int g = found[k][0], miss = 0;
            for (int lo = 0; lo <= 0xffff && miss < 0x400; lo++) {
                int id = g << 16 | lo;
                byte[] v;
                try { v = NativeBackup.read(id); } catch (Throwable t) { miss++; continue; }
                if (v == null) { miss++; continue; }
                miss = 0;
                m.put(id, hex(v));
            }
            if (k % 20 == 0) say("  reading group " + (k + 1) + "/" + found.length + " (" + m.size() + " slots)");
        }
        say("read " + m.size() + " slots in " + (System.currentTimeMillis() - t0) / 1000 + " s");
        return m;
    }

    private static boolean readable(int id) {
        try { return NativeBackup.read(id) != null; } catch (Throwable t) { return false; }
    }

    private void scan() throws Exception {
        say("--- scan: looking for ZZRECIPE");
        Map<Integer, String> all = readAll();
        String mHex = hex(MARKER), mHex16 = hex16(MARKER), mLower = hex("zzrecipe".getBytes()), mBe = hex16be(MARKER);
        int hits = 0;
        for (Map.Entry<Integer, String> e : all.entrySet()) {
            String v = e.getValue();
            if (v.contains(mHex) || v.contains(mHex16) || v.contains(mLower) || v.contains(mBe) || printable(v).toUpperCase().contains("ZZRECIPE")) {
                hits++;
                say(String.format("HIT %08x size=%d attr=%s %s", e.getKey(), v.length() / 2, attr(e.getKey()), v.length() > 160 ? v.substring(0, 160) + "..." : v));
                say("    text: " + printable(v));
            }
        }
        say(hits + " slot(s) hold the marker");
        PrintWriter w = new PrintWriter(snapFile());
        for (Map.Entry<Integer, String> e : all.entrySet()) w.println(String.format("%08x %s", e.getKey(), e.getValue()));
        w.close();
        say("snapshot saved. Now change ONE copyright setting in the camera menu, reopen, press DOWN.");
    }

    private void diff() throws Exception {
        if (!snapFile().exists()) { say("no snapshot yet: press ENTER first"); return; }
        say("--- diff against snapshot");
        Map<Integer, String> old = new HashMap<Integer, String>();
        BufferedReader r = new BufferedReader(new FileReader(snapFile()));
        String line;
        while ((line = r.readLine()) != null) {
            int sp = line.indexOf(' ');
            if (sp > 0) old.put((int) Long.parseLong(line.substring(0, sp), 16), line.substring(sp + 1));
        }
        r.close();
        Map<Integer, String> now = readAll();
        int changed = 0;
        for (Map.Entry<Integer, String> e : now.entrySet()) {
            String was = old.get(e.getKey());
            if (was != null && !was.equals(e.getValue())) {
                changed++;
                say(String.format("CHANGED %08x size=%d attr=%s %s > %s", e.getKey(), e.getValue().length() / 2, attr(e.getKey()),
                    clip(was), clip(e.getValue())));
            }
        }
        say(changed + " slot(s) changed");
    }

    private static String attr(int id) { try { return Integer.toHexString(NativeBackup.attr(id)); } catch (Throwable t) { return "?"; } }

    private static String clip(String h) { return h.length() > 96 ? h.substring(0, 96) + "..." : h; }

    private static String hex(byte[] b) {
        StringBuilder s = new StringBuilder(b.length * 2);
        for (byte x : b) s.append(String.format("%02x", x & 0xff));
        return s.toString();
    }

    private static String hex16(byte[] b) {
        StringBuilder s = new StringBuilder(b.length * 4);
        for (byte x : b) s.append(String.format("%02x00", x & 0xff));
        return s.toString();
    }

    private static String hex16be(byte[] b) {
        StringBuilder s = new StringBuilder(b.length * 4);
        for (byte x : b) s.append(String.format("00%02x", x & 0xff));
        return s.toString();
    }

    private static String printable(String hex) {
        StringBuilder s = new StringBuilder();
        for (int i = 0; i + 1 < hex.length(); i += 2) {
            int c = Integer.parseInt(hex.substring(i, i + 2), 16);
            s.append(c >= 32 && c < 127 ? (char) c : '.');
        }
        return s.toString();
    }
}
