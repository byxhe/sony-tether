package com.sonytether.cam;

import android.os.Environment;

import com.sony.scalar.graphics.AvindexGraphics;

import java.io.File;
import java.io.RandomAccessFile;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * A ~1616x1080 preview of a stored photo, a few hundred KB instead of a 10+ MB original.
 * JPG: the second image of the file's MPF index (Sony writes a 1616x1080 preview there).
 * Otherwise, or if that fails: AvindexGraphics.getScreenNail.
 */
final class Previews {
    private static final Map<String, byte[]> cache = new LinkedHashMap<String, byte[]>() {
        protected boolean removeEldestEntry(Map.Entry<String, byte[]> e) { return size() > 6; }
    };

    static byte[] get(String rel) {
        synchronized (cache) {
            byte[] b = cache.get(rel);
            if (b != null) return b;
        }
        long t0 = System.currentTimeMillis();
        File f = new File(Environment.getExternalStorageDirectory(), rel);
        byte[] b = null;
        String how = "mpf";
        if (rel.toUpperCase().endsWith(".JPG")) {
            try { b = mpfPreview(f); } catch (Throwable t) { Log.e("mpf " + rel, t); }
        }
        if (!isJpeg(b)) {
            how = "screennail";
            try { b = AvindexGraphics.getScreenNail(f.getAbsolutePath()); } catch (Throwable t) { Log.e("screennail " + rel, t); }
        }
        if (!isJpeg(b)) { Log.i("preview " + rel + ": none"); return null; }
        Log.i("preview " + rel + " (" + how + "): " + (b.length / 1024) + " KB in " + (System.currentTimeMillis() - t0) + " ms");
        synchronized (cache) { cache.put(rel, b); }
        return b;
    }

    private static final Map<String, byte[]> thumbs = new LinkedHashMap<String, byte[]>() {
        protected boolean removeEldestEntry(Map.Entry<String, byte[]> e) { return size() > 400; }
    };

    /** the EXIF thumbnail (160x120, ~10 KB) of a JPG, for browsing the whole card; null when it has none */
    static byte[] thumb(String rel) {
        synchronized (thumbs) {
            byte[] b = thumbs.get(rel);
            if (b != null) return b;
        }
        byte[] b = null;
        try { b = exifThumb(new File(Environment.getExternalStorageDirectory(), rel)); } catch (Throwable t) { Log.e("thumb " + rel, t); }
        if (!isJpeg(b)) return null;
        synchronized (thumbs) { thumbs.put(rel, b); }
        return b;
    }

    /** EXIF Orientation (IFD0 tag 0x0112) of a JPG: 1 upright, 6 turned right, 8 turned left, 3 upside down */
    static int orientation(File f) {
        try {
            RandomAccessFile in = open(f);
            try {
                byte[] h = new byte[(int) Math.min(8 * 1024, in.length())];
                in.readFully(h);
                if (h.length < 20 || (h[3] & 0xff) != 0xe1 || h[6] != 'E') return 1;
                int base = 12;
                boolean le = h[base] == 'I';
                int ifd0 = base + u32(h, base + 4, le), n = u16(h, ifd0, le);
                for (int k = 0; k < n; k++) {
                    int e = ifd0 + 2 + 12 * k;
                    if (e + 10 > h.length) break;
                    if (u16(h, e, le) == 0x0112) return u16(h, e + 8, le);
                }
            } finally { in.close(); }
        } catch (Throwable t) {}
        return 1;
    }

    /** IFD1's JPEGInterchangeFormat (0x0201) / Length (0x0202) inside the APP1 Exif segment */
    static byte[] exifThumb(File f) throws Exception {
        RandomAccessFile in = open(f);
        try {
            byte[] h = new byte[(int) Math.min(96 * 1024, in.length())];
            in.readFully(h);
            if (h.length < 12 || (h[2] & 0xff) != 0xff || (h[3] & 0xff) != 0xe1 || h[6] != 'E' || h[7] != 'x') return null;
            int base = 12;                                       // TIFF header after "Exif\0\0"
            boolean le = h[base] == 'I';
            int ifd0 = base + u32(h, base + 4, le);
            int n0 = u16(h, ifd0, le);
            int ifd1 = u32(h, ifd0 + 2 + 12 * n0, le);
            if (ifd1 == 0) return null;
            ifd1 += base;
            int n1 = u16(h, ifd1, le), off = 0, len = 0;
            for (int k = 0; k < n1; k++) {
                int e = ifd1 + 2 + 12 * k, tag = u16(h, e, le);
                if (tag == 0x0201) off = u32(h, e + 8, le);
                if (tag == 0x0202) len = u32(h, e + 8, le);
            }
            if (off <= 0 || len <= 0 || len > 256 * 1024) return null;
            byte[] out = new byte[len];
            in.seek(base + off);
            in.readFully(out);
            return out;
        } finally { in.close(); }
    }

    /**
     * The card refuses a second reader now and then (EBUSY: the camera writing a shot, another request reading):
     * wait a moment and try again instead of failing the preview or thumbnail.
     */
    private static RandomAccessFile open(File f) throws java.io.IOException {
        for (int k = 0; ; k++) {
            try { return new RandomAccessFile(f, "r"); }
            catch (java.io.FileNotFoundException e) {
                if (k >= 8 || String.valueOf(e.getMessage()).indexOf("EBUSY") < 0) throw e;
                try { Thread.sleep(80); } catch (InterruptedException ie) { throw e; }
            }
        }
    }

    private static boolean isJpeg(byte[] b) { return b != null && b.length > 4 && (b[0] & 0xff) == 0xff && (b[1] & 0xff) == 0xd8; }

    /** the largest non-primary image listed in the APP2 "MPF" segment */
    static byte[] mpfPreview(File f) throws Exception {
        RandomAccessFile in = open(f);
        try {
            byte[] head = new byte[(int) Math.min(128 * 1024, in.length())];
            in.readFully(head);
            int i = 2;
            while (i + 4 < head.length && (head[i] & 0xff) == 0xff) {
                int marker = head[i + 1] & 0xff;
                if (marker == 0xda) break;                       // start of scan: no MPF before the image data
                int len = u16(head, i + 2, false);
                if (marker == 0xe2 && i + 8 < head.length && head[i + 4] == 'M' && head[i + 5] == 'P' && head[i + 6] == 'F') {
                    return readEntry(in, head, i + 8);
                }
                i += 2 + len;
            }
            return null;
        } finally { in.close(); }
    }

    private static byte[] readEntry(RandomAccessFile in, byte[] h, int base) throws Exception {
        boolean le = h[base] == 'I';
        int ifd = base + u32(h, base + 4, le);
        int n = u16(h, ifd, le);
        for (int k = 0; k < n; k++) {
            int e = ifd + 2 + 12 * k;
            if (u16(h, e, le) != 0xb002) continue;               // MP Entry
            int count = u32(h, e + 4, le) / 16, at = base + u32(h, e + 8, le);
            int bestSize = 0, bestOff = 0;
            for (int j = 1; j < count; j++) {                   // entry 0 is the full image
                int size = u32(h, at + 16 * j + 4, le), off = u32(h, at + 16 * j + 8, le);
                if (off != 0 && size > bestSize) { bestSize = size; bestOff = base + off; }
            }
            if (bestSize <= 0 || bestSize > 4 * 1024 * 1024) return null;
            byte[] out = new byte[bestSize];
            in.seek(bestOff);
            in.readFully(out);
            return out;
        }
        return null;
    }

    private static int u16(byte[] b, int i, boolean le) {
        return le ? (b[i] & 0xff) | (b[i + 1] & 0xff) << 8 : (b[i] & 0xff) << 8 | (b[i + 1] & 0xff);
    }

    private static int u32(byte[] b, int i, boolean le) {
        return le ? (b[i] & 0xff) | (b[i + 1] & 0xff) << 8 | (b[i + 2] & 0xff) << 16 | (b[i + 3] & 0xff) << 24
                  : (b[i] & 0xff) << 24 | (b[i + 1] & 0xff) << 16 | (b[i + 2] & 0xff) << 8 | (b[i + 3] & 0xff);
    }
}
