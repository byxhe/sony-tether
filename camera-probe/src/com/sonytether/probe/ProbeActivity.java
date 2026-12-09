package com.sonytether.probe;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.ImageFormat;
import android.graphics.Rect;
import android.graphics.YuvImage;
import android.hardware.Camera;
import android.net.wifi.WifiInfo;
import android.net.wifi.WifiManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.text.format.Formatter;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.widget.FrameLayout;
import android.widget.TextView;

import com.sony.scalar.graphics.JpegExporter;
import com.sony.scalar.graphics.OptimizedImage;
import com.sony.scalar.hardware.CameraEx;
import com.sony.scalar.hardware.CameraSequence;
import com.sony.scalar.hardware.DeviceBuffer;
import com.sony.scalar.hardware.DeviceMemory;
import com.sony.scalar.hardware.YUVPlaneExtractor;
import com.sony.scalar.sysutil.ScalarInput;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.util.Arrays;

/**
 * Live view extraction probe. Each wheel key tries one way of getting live view frames out of the camera and
 * logs what happens (screen, memory card TETHPROB/LOG.TXT, and http://camera-ip:8080/).
 *
 *   UP     stock android.hardware.Camera preview callback (on/off)
 *   RIGHT  next YUVPlaneExtractor variant
 *   DOWN   next CameraSequence preview-sequence variant
 *   LEFT   stop everything
 *   ENTER  log status
 *   half / full shutter  focus / take a picture (tests the store-complete listener)
 *   MENU / trash         quit
 */
public class ProbeActivity extends Activity implements SurfaceHolder.Callback {
    private static final String[][] YUV_VARIANTS = {
        {},
        {"ENCODING_FORMAT=s:JPEG", "ENCODING_WIDTH=i:640", "ENCODING_HEIGHT=i:480", "ENCODING_FRAME_RATE=i:30", "GET_ENCODED_DATA_MAX_NUM=i:1"},
        {"ENCODING_FORMAT=s:jpeg", "ENCODING_WIDTH=i:640", "ENCODING_HEIGHT=i:480", "ENCODING_FRAME_RATE=i:30", "GET_ENCODED_DATA_MAX_NUM=i:1"},
        {"ENCODING_FORMAT=i:0", "ENCODING_WIDTH=i:640", "ENCODING_HEIGHT=i:480", "ENCODING_FRAME_RATE=i:30", "GET_ENCODED_DATA_MAX_NUM=i:1"},
        {"ENCODING_FORMAT=i:1", "ENCODING_WIDTH=i:640", "ENCODING_HEIGHT=i:480", "ENCODING_FRAME_RATE=i:30", "GET_ENCODED_DATA_MAX_NUM=i:1"},
        {"ENCODING_FORMAT=s:JPEG", "ENCODING_WIDTH=i:640", "ENCODING_HEIGHT=i:424", "ENCODING_FRAME_RATE=i:30", "GET_ENCODED_DATA_MAX_NUM=i:2", "JPEG_COMPRESS_MAX_SIZE=i:262144"},
        {"ENCODING_FORMAT=s:JPEG", "ENCODING_WIDTH=i:1024", "ENCODING_HEIGHT=i:680", "ENCODING_FRAME_RATE=i:30", "GET_ENCODED_DATA_MAX_NUM=i:2", "JPEG_COMPRESS_MAX_SIZE=i:524288"},
    };
    private static final String[][] SEQ_VARIANTS = {
        {},
        {"PREVIEW_FRAME_WIDTH=i:640", "PREVIEW_FRAME_HEIGHT=i:480", "PREVIEW_FRAME_RATE=i:30", "PREVIEW_FRAME_MAX_NUM=i:1"},
        {"PREVIEW_FRAME_WIDTH=i:640", "PREVIEW_FRAME_HEIGHT=i:480", "PREVIEW_FRAME_RATE=i:30", "PREVIEW_FRAME_MAX_NUM=i:1", "PREVIEW_FRAME_FORMAT=i:0"},
        {"PREVIEW_FRAME_WIDTH=i:640", "PREVIEW_FRAME_HEIGHT=i:480", "PREVIEW_FRAME_RATE=i:30", "PREVIEW_FRAME_MAX_NUM=i:1", "PREVIEW_FRAME_FORMAT=i:1"},
        {"PREVIEW_FRAME_WIDTH=i:640", "PREVIEW_FRAME_HEIGHT=i:480", "PREVIEW_FRAME_RATE=i:30", "PREVIEW_FRAME_MAX_NUM=i:1", "PREVIEW_FRAME_FORMAT=i:2"},
        {"PREVIEW_FRAME_WIDTH=i:1024", "PREVIEW_FRAME_HEIGHT=i:680", "PREVIEW_FRAME_RATE=i:30", "PREVIEW_FRAME_MAX_NUM=i:2"},
    };

    private final Handler main = new Handler();
    private SurfaceHolder holder;
    private TextView statusView, logView;
    private CameraEx cameraEx;
    private Camera camera;
    private HttpServer http;
    private WifiManager wifi;
    private String ip = "-";

    private int yuvNext, seqNext;
    private YUVPlaneExtractor extractor;
    private CameraSequence sequence;
    private JpegExporter exporter;
    private volatile boolean polling;
    private Thread poller;

    private boolean stockOn;
    private HandlerThread encThread;
    private Handler enc;
    private volatile boolean encBusy;
    private int stockCallbacks;
    private long stockWindow;
    private boolean savedOne;

    private interface Source { DeviceMemory[] get(int n) throws Throwable; }

    // ------------------------------------------------------------ lifecycle
    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        Thread.setDefaultUncaughtExceptionHandler(new Thread.UncaughtExceptionHandler() {
            public void uncaughtException(Thread th, Throwable t) { Log.e("UNCAUGHT in " + th.getName(), t); System.exit(1); }
        });
        FrameLayout root = new FrameLayout(this);
        SurfaceView sv = new SurfaceView(this);
        root.addView(sv, new FrameLayout.LayoutParams(-1, -1));
        statusView = text(15, Gravity.TOP);
        logView = text(11, Gravity.BOTTOM);
        root.addView(statusView, new FrameLayout.LayoutParams(-1, -2, Gravity.TOP));
        root.addView(logView, new FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM));
        setContentView(root);
        holder = sv.getHolder();
        holder.setType(SurfaceHolder.SURFACE_TYPE_PUSH_BUFFERS);
        wifi = (WifiManager) getSystemService(Context.WIFI_SERVICE);
        http = new HttpServer();
        Log.setSink(new Log.Sink() { public void onLine() { main.post(refresh); } });
        Log.i("=== Tether Probe 0.1.0 start, " + android.os.Build.MODEL + " sdk " + android.os.Build.VERSION.SDK_INT);
    }

    private TextView text(int size, int gravity) {
        TextView t = new TextView(this);
        t.setTextSize(size);
        t.setTextColor(Color.WHITE);
        t.setBackgroundColor(0x99000000);
        t.setGravity(gravity);
        t.setPadding(6, 2, 6, 2);
        return t;
    }

    private final Runnable refresh = new Runnable() {
        public void run() {
            statusView.setText("http://" + ip + ":" + HttpServer.PORT + "/   " + FrameHub.status()
                + "\nUP stock | RIGHT yuv#" + yuvNext + " | DOWN seq#" + seqNext + " | LEFT stop | MENU quit");
            logView.setText(Log.tail(12));
        }
    };

    @Override
    protected void onResume() {
        super.onResume();
        try {
            cameraEx = CameraEx.open(0, null);
            camera = cameraEx.getNormalCamera();
            holder.addCallback(this);
            Log.i("camera open OK");
        } catch (Throwable t) { Log.e("camera open", t); }
        try {
            cameraEx.setStoreImageCompleteListener(new CameraEx.StoreImageCompleteListener() {
                public void onDone(int r, CameraEx.StoreImageInfo i, CameraEx c) {
                    Log.i("STORED r=" + r + " " + i.DirectoryName + "/" + i.FileName + " no=" + i.FileNo + " mediaId=" + i.MediaId);
                }
            });
        } catch (Throwable t) { Log.e("store listener", t); }
        setAutoPowerOff(false);
        http.start();
        try { wifi.setWifiEnabled(true); } catch (Throwable t) { Log.e("wifi enable", t); }
        main.post(wifiPoll);
        encThread = new HandlerThread("enc");
        encThread.start();
        enc = new Handler(encThread.getLooper());
        main.post(refresh);
    }

    @Override
    protected void onPause() {
        super.onPause();
        Log.i("pause");
        stopAll();
        main.removeCallbacks(wifiPoll);
        http.stop();
        try { wifi.setWifiEnabled(false); } catch (Throwable t) {}
        setAutoPowerOff(true);
        holder.removeCallback(this);
        try { if (camera != null) camera.stopPreview(); } catch (Throwable t) {}
        try { if (cameraEx != null) cameraEx.release(); } catch (Throwable t) {}
        cameraEx = null;
        camera = null;
        if (encThread != null) encThread.quit();
    }

    public void surfaceCreated(SurfaceHolder h) {
        try {
            camera.setPreviewDisplay(h);
            camera.startPreview();
            Camera.Parameters p = camera.getParameters();
            Camera.Size s = p.getPreviewSize();
            Log.i("preview started " + s.width + "x" + s.height + " fmt=" + p.getPreviewFormat());
        } catch (Throwable t) { Log.e("startPreview", t); }
    }
    public void surfaceChanged(SurfaceHolder h, int f, int w, int hh) {}
    public void surfaceDestroyed(SurfaceHolder h) {}

    private void setAutoPowerOff(boolean on) {
        Intent i = new Intent("com.android.server.DAConnectionManagerService.apo");
        i.putExtra("apo_info", on ? "APO/NORMAL" : "APO/NO");
        sendBroadcast(i);
    }

    private final Runnable wifiPoll = new Runnable() {
        public void run() {
            try {
                WifiInfo w = wifi.getConnectionInfo();
                int a = w == null ? 0 : w.getIpAddress();
                String now = a == 0 ? "-" : Formatter.formatIpAddress(a);
                if (!now.equals(ip)) {
                    ip = now;
                    Log.i(a == 0 ? "wifi: no IP (state " + wifi.getWifiState() + ")" : "wifi: " + w.getSSID() + "  ->  http://" + ip + ":" + HttpServer.PORT + "/");
                }
            } catch (Throwable t) { Log.e("wifi poll", t); }
            main.postDelayed(this, 1500);
        }
    };

    // ------------------------------------------------------------ keys
    @Override
    public boolean onKeyDown(int keyCode, KeyEvent e) {
        if (e.getRepeatCount() > 0) return true;
        switch (e.getScanCode()) {
            case ScalarInput.ISV_KEY_UP: toggleStock(); return true;
            case ScalarInput.ISV_KEY_RIGHT: startYuv(); return true;
            case ScalarInput.ISV_KEY_DOWN: startSeq(); return true;
            case ScalarInput.ISV_KEY_LEFT: stopAll(); Log.i("stopped all"); return true;
            case ScalarInput.ISV_KEY_ENTER: Log.i("status: " + FrameHub.status() + " ip=" + ip); return true;
            case ScalarInput.ISV_KEY_S1_1:
                try { camera.autoFocus(null); } catch (Throwable t) { Log.e("autoFocus", t); }
                return true;
            case ScalarInput.ISV_KEY_S2:
                Log.i("takePicture");
                try { camera.takePicture(null, null, null); } catch (Throwable t) { Log.e("takePicture", t); }
                return true;
            case ScalarInput.ISV_KEY_MENU:
            case ScalarInput.ISV_KEY_SK1:
            case ScalarInput.ISV_KEY_DELETE:
                finish(); return true;
            default:
                return super.onKeyDown(keyCode, e);
        }
    }

    @Override
    public boolean onKeyUp(int keyCode, KeyEvent e) {
        switch (e.getScanCode()) {
            case ScalarInput.ISV_KEY_S1_1:
                try { camera.cancelAutoFocus(); } catch (Throwable t) {}
                return true;
            case ScalarInput.ISV_KEY_S2:
                try { cameraEx.cancelTakePicture(); } catch (Throwable t) {}
                return true;
            default:
                return true;
        }
    }

    // ------------------------------------------------------------ probe 1: stock preview callback
    private void toggleStock() {
        if (stockOn) { stopStock(); Log.i("stock: off"); return; }
        stopAll();
        stockOn = true;
        savedOne = false;
        stockCallbacks = 0;
        stockWindow = System.currentTimeMillis();
        try {
            Camera.Parameters p = camera.getParameters();
            Log.i("stock: preview " + p.getPreviewSize().width + "x" + p.getPreviewSize().height + " fmt=" + p.getPreviewFormat()
                + " sizes=" + sizes(p) + " fps=" + p.getSupportedPreviewFrameRates());
        } catch (Throwable t) { Log.e("stock params", t); }
        try {
            camera.setPreviewCallback(new Camera.PreviewCallback() {
                public void onPreviewFrame(final byte[] data, Camera c) { onStockFrame(data, c); }
            });
            Log.i("stock: setPreviewCallback OK, waiting for frames");
        } catch (Throwable t) { Log.e("stock setPreviewCallback", t); stockOn = false; return; }
        main.postDelayed(new Runnable() {
            public void run() { if (stockOn && stockCallbacks == 0) Log.i("stock: 0 callbacks after 4s"); }
        }, 4000);
    }

    private static String sizes(Camera.Parameters p) {
        StringBuilder b = new StringBuilder();
        try { for (Camera.Size s : p.getSupportedPreviewSizes()) b.append(s.width).append('x').append(s.height).append(' '); }
        catch (Throwable t) { b.append("?"); }
        return b.toString();
    }

    private void onStockFrame(final byte[] data, Camera c) {
        stockCallbacks++;
        if (stockCallbacks == 1) Log.i("stock: first callback, " + (data == null ? "null" : data.length + " bytes, head " + Log.hex(data, 8)));
        long now = System.currentTimeMillis();
        if (now - stockWindow >= 3000) {
            Log.i(String.format("stock: %.1f callbacks/s", stockCallbacks * 1000f / (now - stockWindow)));
            stockCallbacks = 0;
            stockWindow = now;
        }
        if (data == null || encBusy) return;
        final Camera.Size s;
        final int fmt;
        try { Camera.Parameters p = c.getParameters(); s = p.getPreviewSize(); fmt = p.getPreviewFormat(); }
        catch (Throwable t) { return; }
        encBusy = true;
        final byte[] copy = data.clone();
        enc.post(new Runnable() {
            public void run() {
                try {
                    byte[] jpeg;
                    if (FrameHub.isJpeg(copy)) jpeg = copy;
                    else if (fmt == ImageFormat.NV21 || fmt == ImageFormat.YUY2) {
                        ByteArrayOutputStream out = new ByteArrayOutputStream();
                        new YuvImage(copy, fmt, s.width, s.height, null).compressToJpeg(new Rect(0, 0, s.width, s.height), 70, out);
                        jpeg = out.toByteArray();
                    } else { jpeg = null; }
                    if (jpeg != null) { FrameHub.publish(jpeg, "stock"); saveFirst("stock", jpeg); }
                } catch (Throwable t) { Log.e("stock encode", t); }
                encBusy = false;
            }
        });
    }

    private void stopStock() {
        if (!stockOn) return;
        stockOn = false;
        try { camera.setPreviewCallback(null); } catch (Throwable t) {}
    }

    // ------------------------------------------------------------ probe 2: YUVPlaneExtractor
    private void startYuv() {
        stopAll();
        final int v = yuvNext;
        yuvNext = (yuvNext + 1) % YUV_VARIANTS.length;
        Log.i("yuv#" + v + " " + Arrays.toString(YUV_VARIANTS[v]));
        try {
            YUVPlaneExtractor.Options o = new YUVPlaneExtractor.Options();
            for (String spec : YUV_VARIANTS[v]) applyYuv(o, spec);
            extractor = new YUVPlaneExtractor();
            extractor.startExtracting(o);
            Log.i("yuv#" + v + " startExtracting OK");
        } catch (Throwable t) { Log.e("yuv#" + v + " start", t); stopYuv(); return; }
        poll("yuv#" + v, new Source() { public DeviceMemory[] get(int n) { return extractor.getEncodedData(n); } });
    }

    private static void applyYuv(YUVPlaneExtractor.Options o, String spec) {
        String[] kv = spec.split("=", 2);
        String val = kv[1].substring(2);
        if (kv[1].startsWith("i:")) o.setOption(kv[0], Integer.parseInt(val));
        else if (kv[1].startsWith("b:")) o.setOption(kv[0], Boolean.parseBoolean(val));
        else o.setOption(kv[0], val);
    }

    private void stopYuv() {
        if (extractor == null) return;
        try { extractor.stopExtracting(); } catch (Throwable t) { Log.e("yuv stop", t); }
        try { extractor.release(); } catch (Throwable t) {}
        extractor = null;
    }

    // ------------------------------------------------------------ probe 3: CameraSequence preview sequence
    private void startSeq() {
        stopAll();
        final int v = seqNext;
        seqNext = (seqNext + 1) % SEQ_VARIANTS.length;
        Log.i("seq#" + v + " " + Arrays.toString(SEQ_VARIANTS[v]));
        try {
            CameraSequence.Options o = new CameraSequence.Options();
            for (String spec : SEQ_VARIANTS[v]) applySeq(o, spec);
            sequence = CameraSequence.open(cameraEx);
            Log.i("seq#" + v + " open OK");
            sequence.startPreviewSequence(o);
            Log.i("seq#" + v + " startPreviewSequence OK");
        } catch (Throwable t) { Log.e("seq#" + v + " start", t); stopSeq(); return; }
        poll("seq#" + v, new Source() {
            public DeviceMemory[] get(int n) {
                DeviceMemory[] m = sequence.getPreviewSequenceFrames(n);
                return m;
            }
        });
    }

    private static void applySeq(CameraSequence.Options o, String spec) {
        String[] kv = spec.split("=", 2);
        String val = kv[1].substring(2);
        if (kv[1].startsWith("i:")) o.setOption(kv[0], Integer.parseInt(val));
        else if (kv[1].startsWith("b:")) o.setOption(kv[0], Boolean.parseBoolean(val));
        else o.setOption(kv[0], val);
    }

    private void stopSeq() {
        if (sequence == null) return;
        try { sequence.stopPreviewSequence(); } catch (Throwable t) { Log.e("seq stop", t); }
        try { sequence.release(); } catch (Throwable t) {}
        sequence = null;
    }

    // ------------------------------------------------------------ shared polling
    private void poll(final String name, final Source src) {
        polling = true;
        savedOne = false;
        poller = new Thread(new Runnable() {
            public void run() {
                int arg = 1, calls = 0, empty = 0, frames = 0, described = 0;
                long start = System.currentTimeMillis(), window = start, lastFrame = 0;
                while (polling) {
                    DeviceMemory[] arr;
                    try {
                        if (calls == 0) Log.i(name + " first get(" + arg + ")...");
                        arr = src.get(arg);
                        calls++;
                    } catch (IllegalArgumentException t) {
                        Log.e(name + " get(" + arg + ")", t);
                        if (arg == 1) { arg = 0; continue; }
                        break;
                    } catch (Throwable t) { Log.e(name + " get(" + arg + ")", t); break; }
                    if (arr == null || arr.length == 0) {
                        empty++;
                        sleep(15);
                    } else {
                        for (DeviceMemory m : arr) {
                            if (described < 3) { described++; Log.i(name + " got " + describe(m)); }
                            byte[] b = bytes(name, m);
                            try { m.release(); } catch (Throwable t) {}
                            if (b == null) continue;
                            if (described <= 3 && frames == 0) Log.i(name + " data " + b.length + " bytes, head " + Log.hex(b, 8));
                            if (FrameHub.isJpeg(b)) {
                                frames++;
                                lastFrame = System.currentTimeMillis();
                                FrameHub.publish(b, name);
                                saveFirst(name.replace("#", ""), b);
                            } else if (frames == 0 && !savedOne) { savedOne = true; Log.saveFile(name.replace("#", "") + ".bin", b); }
                        }
                    }
                    long now = System.currentTimeMillis();
                    if (now - window >= 3000) {
                        Log.i(String.format("%s: calls=%d empty=%d jpeg=%d (%.1f fps)", name, calls, empty, frames,
                            frames * 1000f / (now - start)));
                        window = now;
                    }
                    if (frames == 0 && now - start > 6000) { Log.i(name + ": no JPEG frames in 6s, giving up"); break; }
                    if (frames > 0 && now - lastFrame > 5000) { Log.i(name + ": frames stopped"); break; }
                }
                final Thread self = Thread.currentThread();
                main.post(new Runnable() {
                    public void run() { if (poller == self) { polling = false; poller = null; stopNative(); } }
                });
            }
        }, "poll-" + name);
        poller.start();
    }

    private String describe(DeviceMemory m) {
        if (m == null) return "null";
        StringBuilder b = new StringBuilder(m.getClass().getName());
        try { b.append(" valid=").append(m.isValid()); } catch (Throwable t) {}
        try { if (m instanceof DeviceBuffer) b.append(" size=").append(((DeviceBuffer) m).getSize()); } catch (Throwable t) { b.append(" size?").append(t); }
        try {
            if (m instanceof OptimizedImage) {
                OptimizedImage o = (OptimizedImage) m;
                b.append(" ").append(o.getWidth()).append('x').append(o.getHeight()).append(" fmt=").append(o.getImageFormat());
            }
        } catch (Throwable t) { b.append(" dims?").append(t); }
        return b.toString();
    }

    private byte[] bytes(String name, DeviceMemory m) {
        try {
            if (m instanceof DeviceBuffer) {
                DeviceBuffer d = (DeviceBuffer) m;
                byte[] b = new byte[d.getSize()];
                d.read(b);
                return b;
            }
            if (m instanceof OptimizedImage) {
                if (exporter == null) exporter = new JpegExporter();
                JpegExporter.Options o = new JpegExporter.Options();
                o.quality = JpegExporter.Options.STANDARD;
                o.rotateDegree = JpegExporter.Options.ROTATE_DEGREE_0;
                return readAll(exporter.encode((OptimizedImage) m, o));
            }
        } catch (Throwable t) { Log.e(name + " read", t); }
        return null;
    }

    private static byte[] readAll(InputStream in) throws Exception {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[32768];
        int n;
        while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
        in.close();
        return out.toByteArray();
    }

    private void saveFirst(String name, byte[] jpeg) {
        if (savedOne) return;
        savedOne = true;
        Log.saveFile(name + ".jpg", jpeg);
    }

    private void stopNative() {
        stopYuv();
        stopSeq();
        if (exporter != null) { try { exporter.release(); } catch (Throwable t) {} exporter = null; }
    }

    private void stopAll() {
        stopStock();
        polling = false;
        Thread p = poller;
        if (p != null) { try { p.join(1500); } catch (InterruptedException e) {} if (p.isAlive()) Log.i("poller still blocked in a native call"); }
        poller = null;
        stopNative();
    }

    private static void sleep(long ms) { try { Thread.sleep(ms); } catch (InterruptedException e) {} }
}
