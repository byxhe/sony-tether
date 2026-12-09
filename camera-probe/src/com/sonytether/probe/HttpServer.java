package com.sonytether.probe;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.ServerSocket;
import java.net.Socket;

/**
 * Tiny HTTP server: / (viewer page with a millisecond clock for latency checks), /stream (MJPEG),
 * /frame.jpg, /log, /status.
 */
final class HttpServer implements Runnable {
    static final int PORT = 8080;
    private ServerSocket server;
    private volatile boolean running;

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
            server = new ServerSocket(PORT);
            server.setReuseAddress(true);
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
            String path = req.split(" ").length > 1 ? req.split(" ")[1] : "/";
            OutputStream out = s.getOutputStream();
            if (path.startsWith("/stream")) stream(out);
            else if (path.startsWith("/frame.jpg")) {
                byte[] f = FrameHub.latest();
                if (f == null) text(out, 404, "no frame yet");
                else { header(out, 200, "image/jpeg", f.length); out.write(f); }
            } else if (path.startsWith("/log")) text(out, 200, Log.all());
            else if (path.startsWith("/status")) text(out, 200, FrameHub.status());
            else html(out);
            out.flush();
            s.close();
        } catch (Throwable t) {
            try { s.close(); } catch (Throwable u) {}
        }
    }

    private void stream(OutputStream out) throws Exception {
        out.write(("HTTP/1.0 200 OK\r\nCache-Control: no-cache\r\nConnection: close\r\n"
                + "Content-Type: multipart/x-mixed-replace; boundary=frame\r\n\r\n").getBytes());
        int seq = -1;
        while (running) {
            Object[] f = FrameHub.next(seq, 5000);
            if (f == null) continue;
            seq = (Integer) f[0];
            byte[] b = (byte[]) f[1];
            out.write(("--frame\r\nContent-Type: image/jpeg\r\nContent-Length: " + b.length + "\r\n\r\n").getBytes());
            out.write(b);
            out.write("\r\n".getBytes());
            out.flush();
        }
    }

    private static void header(OutputStream out, int code, String type, int len) throws Exception {
        out.write(("HTTP/1.0 " + code + " OK\r\nCache-Control: no-cache\r\nConnection: close\r\nContent-Type: " + type
                + "\r\nContent-Length: " + len + "\r\n\r\n").getBytes());
    }

    private static void text(OutputStream out, int code, String body) throws Exception {
        byte[] b = body.getBytes("UTF-8");
        header(out, code, "text/plain; charset=utf-8", b.length);
        out.write(b);
    }

    private static void html(OutputStream out) throws Exception {
        String page = "<!doctype html><meta charset=utf-8><title>Tether Probe</title>"
            + "<style>body{background:#111;color:#eee;font:14px monospace;margin:12px}"
            + "#clock{font-size:64px;font-weight:bold}img{max-width:100%;background:#000}"
            + "pre{white-space:pre-wrap;font-size:12px}</style>"
            + "<div id=clock>0</div><div id=st></div><img src=/stream><pre id=log></pre>"
            + "<script>var c=document.getElementById('clock');"
            + "(function t(){c.textContent=(Date.now()%100000);requestAnimationFrame(t)})();"
            + "setInterval(function(){fetch('/status').then(r=>r.text()).then(t=>st.textContent=t);"
            + "fetch('/log').then(r=>r.text()).then(t=>log.textContent=t.split('\\n').slice(-40).join('\\n'))},1000);"
            + "</script>";
        byte[] b = page.getBytes("UTF-8");
        header(out, 200, "text/html; charset=utf-8", b.length);
        out.write(b);
    }
}
