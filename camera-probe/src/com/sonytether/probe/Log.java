package com.sonytether.probe;

import android.os.Environment;

import java.io.File;
import java.io.FileOutputStream;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.LinkedList;

/** Log to memory (for the screen and /log), and to the memory card line by line, so a native crash still leaves a trail. */
final class Log {
    interface Sink { void onLine(); }

    private static final int KEEP = 500;
    private static final LinkedList<String> lines = new LinkedList<String>();
    private static final SimpleDateFormat TS = new SimpleDateFormat("HH:mm:ss.SSS");
    private static Sink sink;

    static File dir() { return new File(Environment.getExternalStorageDirectory(), "TETHPROB"); }

    static void setSink(Sink s) { sink = s; }

    static void i(String msg) {
        String line = TS.format(new Date()) + " " + msg;
        synchronized (lines) {
            lines.add(line);
            while (lines.size() > KEEP) lines.removeFirst();
        }
        try {
            File d = dir();
            d.mkdirs();
            FileOutputStream out = new FileOutputStream(new File(d, "LOG.TXT"), true);
            out.write((line + "\n").getBytes("UTF-8"));
            out.getFD().sync();
            out.close();
        } catch (Throwable t) {}
        Sink s = sink;
        if (s != null) s.onLine();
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
            d.mkdirs();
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
