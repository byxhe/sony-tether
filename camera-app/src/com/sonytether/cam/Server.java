package com.sonytether.cam;

import android.os.Environment;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URLDecoder;
import java.util.List;

/**
 * HTTP API for the phone app (port 8080):
 *   GET /info            camera JSON
 *   GET /live            MJPEG live view (multipart/x-mixed-replace)
 *   GET /events          one JSON event per line, held open; {"type":"ping"} every 10 s
 *   GET /file?path=DCIM/...  a file from the memory card
 *   GET /log             the app's log file (internal storage), after a status line
 *   GET /files           every file in the app's data directory with its size, and /data's directories (storage use)
 *   GET /status          {"free":bytes,"logFailures":n,"logError":…,"cleanQueue":n,"cleanStuck":b}
 *   GET /list?limit=N    the newest N stills on the card (JPG with its ARW), newest first, for importing
 *   GET /thumb?path=     a JPG's 160x120 EXIF thumbnail, for browsing the card
 *   GET /delete?path=&size=  delete a JPG-only shot the phone holds (size must match); &user=1: the user's own delete, any shot, RAW too. Queued, done when the camera is idle
 *   GET /shutter         autofocus + take a picture
 *   GET /exposure[?op=]  exposure state; op = ap+ ap- ss+ ss- iso=N ev=N wb=NAME
 *   GET /timer?s=N  /interval?count=N&sec=N  /bracket?count=3|5&step=N  /stop  /job   camera-side shooting jobs
 *   GET /focus?x=0..1&y=0..1   touch focus (experimental)     GET /mf?d=-2..2   nudge manual focus (experimental)
 *   GET /settings        focus mode, focus area, metering, drive, WB, DRO, effect (values, Korean names) and silent
 *   GET /setting?kind=&value=   change one of them (kind silent: value true / false); answers /settings
 *   GET /                browser test page
 */
final class Server implements Runnable {
    interface Control {
        void shutter();
        String infoJson();
        String exposure(String op);
        String command(String path, java.util.Map<String, String> query);
        android.content.ContentResolver resolver();
    }

    static final int PORT = 8080;
    private final LiveView live;
    private final Control control;
    private ServerSocket server;
    private volatile boolean running;
    private volatile int eventClients;
    /** files being sent right now; live view drops to 5 fps meanwhile so the photo gets the bandwidth */
    private final java.util.concurrent.atomic.AtomicInteger transfers = new java.util.concurrent.atomic.AtomicInteger();

    Server(LiveView live, Control control) { this.live = live; this.control = control; }

    int eventClients() { return eventClients; }

    void start() {
        if (running) return;
        running = true;
        new Thread(this, "http").start();
    }

    void stop() {
        running = false;
        try { if (server != null) server.close(); } catch (Throwable t) {}
    }

    public void run() {
        try {
            server = new ServerSocket();
            server.setReuseAddress(true);
            server.bind(new java.net.InetSocketAddress(PORT));
            Log.i("http: listening on :" + PORT);
            while (running) {
                final Socket s = server.accept();
                new Thread(new Runnable() { public void run() { handle(s); } }, "http-conn").start();
            }
        } catch (Throwable t) {
            if (running) Log.e("http", t);
        }
    }

    private void handle(Socket s) {
        try {
            s.setTcpNoDelay(true);
            s.setSendBufferSize(256 * 1024);
            BufferedReader in = new BufferedReader(new InputStreamReader(s.getInputStream()));
            String req = in.readLine();
            if (req == null) { s.close(); return; }
            String[] parts = req.split(" ");
            String target = parts.length > 1 ? parts[1] : "/";
            String path = target, query = "";
            int qi = target.indexOf('?');
            if (qi >= 0) { path = target.substring(0, qi); query = target.substring(qi + 1); }
            OutputStream out = s.getOutputStream();
            if (path.equals("/live")) live(out);
            else if (path.equals("/events")) events(out, param(query, "after"), param(query, "boot"));
            else if (path.equals("/file")) file(out, param(query, "path"));
            else if (path.equals("/preview")) preview(out, param(query, "path"));
            else if (path.equals("/log")) logFile(out);
            else if (path.equals("/status")) json(out, Log.health());
            else if (path.equals("/files")) json(out, Log.files());
            else if (path.equals("/list")) json(out, list(param(query, "limit")));
            else if (path.equals("/thumb")) thumb(out, param(query, "path"));
            else if (path.equals("/delete")) {
                long size = -1;
                try { size = Long.parseLong(param(query, "size")); } catch (Exception e) {}
                json(out, CardCleaner.queue(param(query, "path"), size, "1".equals(param(query, "user"))));
            }
            else if (path.equals("/shutter")) { control.shutter(); json(out, "{\"ok\":true}"); }
            else if (path.equals("/info")) json(out, control.infoJson());
            else if (path.equals("/exposure")) json(out, control.exposure(param(query, "op")));
            else if (path.equals("/timer") || path.equals("/interval") || path.equals("/bracket") || path.equals("/stop")
                    || path.equals("/job") || path.equals("/focus") || path.equals("/mf")
                    || path.equals("/settings") || path.equals("/setting")) json(out, control.command(path, params(query)));
            else html(out);
            out.flush();
            s.close();
        } catch (Throwable t) {
            try { s.close(); } catch (Throwable u) {}
        }
    }

    private void live(OutputStream out) throws Exception {
        out.write(("HTTP/1.0 200 OK\r\nCache-Control: no-cache\r\nConnection: close\r\n"
                + "Content-Type: multipart/x-mixed-replace; boundary=frame\r\n\r\n").getBytes());
        live.attach();
        try {
            int seq = -1;
            long lastSent = 0;
            while (running) {
                if (transfers.get() > 0) {
                    long wait = 200 - (System.currentTimeMillis() - lastSent);
                    if (wait > 0) { Thread.sleep(wait); continue; }
                }
                Object[] f = live.next(seq, 5000);
                if (f == null) continue;
                seq = (Integer) f[0];
                byte[] b = (byte[]) f[1];
                out.write(("--frame\r\nContent-Type: image/jpeg\r\nContent-Length: " + b.length + "\r\n\r\n").getBytes());
                out.write(b);
                out.write("\r\n".getBytes());
                out.flush();
                lastSent = System.currentTimeMillis();
            }
        } finally { live.detach(); }
    }

    private void events(OutputStream out, String after, String boot) throws Exception {
        out.write(("HTTP/1.0 200 OK\r\nCache-Control: no-cache\r\nConnection: close\r\n"
                + "Content-Type: application/x-ndjson\r\n\r\n").getBytes());
        long seq = Events.current();
        long missed = 0;
        if (Events.BOOT.equals(boot)) {                          // the same run: send what the phone missed
            try { long from = Events.resumeFrom(Long.parseLong(after)); missed = seq - from; seq = from; } catch (Exception e) {}
        }
        out.write((control.infoJson().replaceFirst("\\{", "{\"type\":\"hello\",\"boot\":\"" + Events.BOOT + "\",") + "\n").getBytes("UTF-8"));
        out.flush();
        eventClients++;
        Log.i("events: phone connected (" + eventClients + ")" + (missed > 0 ? ", " + missed + " missed events resent" : ""));
        Log.notice(Ko.PHONE_JOINED);
        try {
            while (running) {
                Object[] r = Events.since(seq, 10000);
                seq = (Long) r[0];
                @SuppressWarnings("unchecked") List<String> lines = (List<String>) r[1];
                if (lines.isEmpty()) out.write("{\"type\":\"ping\"}\n".getBytes());
                for (String l : lines) out.write((l + "\n").getBytes("UTF-8"));
                out.flush();
            }
        } finally {
            eventClients--;
            Log.i("events: phone disconnected (" + eventClients + ")");
            if (eventClients == 0) Log.notice(Ko.PHONE_LEFT);
        }
    }

    /** the app's log (it lives in internal storage now, off the card): the previous file, then the current one */
    private void logFile(OutputStream out) throws Exception {
        out.write("HTTP/1.0 200 OK\r\nConnection: close\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n".getBytes());
        out.write(("status: " + Log.health() + "\n").getBytes("UTF-8"));   // free space, lost log lines, clean-up queue
        File cur = Log.file();
        if (cur != null) {
            for (File f : new File[] { new File(cur.getParentFile(), "LOG.OLD"), cur }) {
                if (!f.isFile()) continue;
                FileInputStream in = new FileInputStream(f);
                byte[] buf = new byte[16 * 1024];
                int n;
                try { while ((n = in.read(buf)) > 0) out.write(buf, 0, n); } finally { in.close(); }
            }
        }
        out.flush();
    }

    private void file(OutputStream out, String rel) throws Exception {
        if (rel == null || !rel.startsWith("DCIM/") || rel.contains("..")) { text(out, 400, "bad path"); return; }
        File f = new File(Environment.getExternalStorageDirectory(), rel);
        if (!f.isFile()) { text(out, 404, "not found"); return; }
        String type = rel.toUpperCase().endsWith(".JPG") ? "image/jpeg" : "application/octet-stream";
        long len = f.length();
        out.write(("HTTP/1.0 200 OK\r\nConnection: close\r\nContent-Type: " + type + "\r\nContent-Length: " + len + "\r\n\r\n").getBytes());
        FileInputStream in = new FileInputStream(f);
        byte[] buf = new byte[64 * 1024];
        int n;
        long t0 = System.currentTimeMillis();
        transfers.incrementAndGet();
        try { while ((n = in.read(buf)) > 0) out.write(buf, 0, n); }
        finally { transfers.decrementAndGet(); in.close(); }
        out.flush();
        long ms = System.currentTimeMillis() - t0;
        Log.i("sent " + f.getName() + " " + (len / 1024) + " KB in " + ms + " ms");
        Log.notice(String.format(Ko.SENT_ORIGINAL, f.getName(), ms / 1000f));
    }

    /** stills on the card, newest first: one entry per shot, its JPG and/or ARW */
    private static String list(String limitParam) {
        int limit = 300;
        try { limit = Math.max(1, Math.min(2000, Integer.parseInt(limitParam))); } catch (Exception e) {}
        File dcim = new File(Environment.getExternalStorageDirectory(), "DCIM");
        java.util.List<File[]> shots = new java.util.ArrayList<File[]>();   // {jpg, arw}
        File[] dirs = dcim.listFiles();
        if (dirs != null) for (File d : dirs) {
            if (!d.isDirectory()) continue;
            File[] files = d.listFiles();
            if (files == null) continue;
            java.util.Map<String, File[]> byName = new java.util.HashMap<String, File[]>();
            for (File f : files) {
                String n = f.getName().toUpperCase();
                int dot = n.lastIndexOf('.');
                if (dot < 0) continue;
                String base = f.getName().substring(0, dot), ext = n.substring(dot + 1);
                if (!ext.equals("JPG") && !ext.equals("ARW")) continue;
                File[] pair = byName.get(base);
                if (pair == null) { pair = new File[2]; byName.put(base, pair); shots.add(pair); }
                pair[ext.equals("JPG") ? 0 : 1] = f;
            }
        }
        java.util.Collections.sort(shots, new java.util.Comparator<File[]>() {
            public int compare(File[] a, File[] b) {
                long x = (a[0] != null ? a[0] : a[1]).lastModified(), y = (b[0] != null ? b[0] : b[1]).lastModified();
                return x < y ? 1 : x > y ? -1 : 0;
            }
        });
        StringBuilder b = new StringBuilder("{\"shots\":[");
        String root = Environment.getExternalStorageDirectory().getAbsolutePath() + "/";
        for (int i = 0; i < shots.size() && i < limit; i++) {
            File[] p = shots.get(i);
            File any = p[0] != null ? p[0] : p[1];
            String name = any.getName().substring(0, any.getName().lastIndexOf('.'));
            if (i > 0) b.append(',');
            b.append("{\"name\":").append(Events.q(name))
             .append(",\"jpg\":").append(p[0] == null ? "null" : Events.q(p[0].getAbsolutePath().substring(root.length())))
             .append(",\"jpgSize\":").append(p[0] == null ? 0 : p[0].length())
             .append(",\"raw\":").append(p[1] == null ? "null" : Events.q(p[1].getAbsolutePath().substring(root.length())))
             .append(",\"rawSize\":").append(p[1] == null ? 0 : p[1].length())
             .append(",\"t\":").append(any.lastModified())
             .append(",\"rot\":").append(p[0] == null ? 1 : Previews.orientation(p[0])).append('}');
        }
        b.append("],\"total\":").append(shots.size()).append('}');
        Log.i("list: " + shots.size() + " shots on the card");
        return b.toString();
    }

    private void thumb(OutputStream out, String rel) throws Exception {
        if (rel == null || !rel.startsWith("DCIM/") || rel.contains("..")) { text(out, 400, "bad path"); return; }
        byte[] b = rel.toUpperCase().endsWith(".JPG") ? Previews.thumb(rel) : null;
        if (b == null) b = Previews.get(rel);                     // no EXIF thumbnail (or an ARW): the 1616 px preview
        if (b == null) { text(out, 404, "no thumbnail"); return; }
        out.write(("HTTP/1.0 200 OK\r\nConnection: close\r\nCache-Control: max-age=86400\r\nContent-Type: image/jpeg\r\nContent-Length: " + b.length + "\r\n\r\n").getBytes());
        out.write(b);
    }

    private void preview(OutputStream out, String rel) throws Exception {
        if (rel == null || !rel.startsWith("DCIM/") || rel.contains("..")) { text(out, 400, "bad path"); return; }
        byte[] b = Previews.get(rel);
        if (b == null) { text(out, 404, "no preview"); return; }
        out.write(("HTTP/1.0 200 OK\r\nConnection: close\r\nContent-Type: image/jpeg\r\nContent-Length: " + b.length + "\r\n\r\n").getBytes());
        out.write(b);
        out.flush();
        Log.notice(String.format(Ko.SENT_PREVIEW, new java.io.File(rel).getName()));
    }

    private static java.util.Map<String, String> params(String query) {
        java.util.Map<String, String> m = new java.util.HashMap<String, String>();
        for (String kv : query.split("&")) {
            int e = kv.indexOf('=');
            if (e > 0) try { m.put(kv.substring(0, e), URLDecoder.decode(kv.substring(e + 1), "UTF-8")); } catch (Exception x) {}
        }
        return m;
    }

    private static String param(String query, String name) {
        for (String kv : query.split("&")) {
            int e = kv.indexOf('=');
            if (e > 0 && kv.substring(0, e).equals(name)) {
                try { return URLDecoder.decode(kv.substring(e + 1), "UTF-8"); } catch (Exception x) { return null; }
            }
        }
        return null;
    }

    private static void json(OutputStream out, String body) throws Exception {
        byte[] b = body.getBytes("UTF-8");
        out.write(("HTTP/1.0 200 OK\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: " + b.length + "\r\n\r\n").getBytes());
        out.write(b);
    }

    private static void text(OutputStream out, int code, String body) throws Exception {
        byte[] b = body.getBytes("UTF-8");
        out.write(("HTTP/1.0 " + code + " X\r\nConnection: close\r\nContent-Type: text/plain\r\nContent-Length: " + b.length + "\r\n\r\n").getBytes());
        out.write(b);
    }

    private static void html(OutputStream out) throws Exception {
        String page = "<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'><title>Tether Cam</title>"
            + "<style>body{background:#111;color:#eee;font:14px sans-serif;margin:12px}img{max-width:100%}"
            + "#clock{font:bold 48px monospace}button{font-size:20px;padding:8px 20px}</style>"
            + "<div id=clock></div><img src=/live><p><button onclick=\"fetch('/shutter')\">Shutter</button></p>"
            + "<p id=st></p><img id=last>"
            + "<script>(function t(){clock.textContent=Date.now()%100000;requestAnimationFrame(t)})();"
            + "fetch('/events').then(r=>{const rd=r.body.getReader(),dec=new TextDecoder();let buf='';"
            + "(function pump(){rd.read().then(({value,done})=>{if(done)return;buf+=dec.decode(value);"
            + "let i;while((i=buf.indexOf('\\n'))>=0){const e=JSON.parse(buf.slice(0,i));buf=buf.slice(i+1);"
            + "if(e.type=='photo'&&e.jpg){st.textContent=e.jpg;last.src='/file?path='+encodeURIComponent(e.jpg)}}pump()})})()});"
            + "</script>";
        byte[] b = page.getBytes("UTF-8");
        out.write(("HTTP/1.0 200 OK\r\nConnection: close\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: " + b.length + "\r\n\r\n").getBytes());
        out.write(b);
    }
}
