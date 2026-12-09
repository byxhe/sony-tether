package com.sonytether.cam;

import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;

/** Announces the camera once a second by UDP broadcast so the phone finds it without typing an IP. */
final class Beacon implements Runnable {
    static final int PORT = 47800;
    private volatile String message;
    private volatile boolean running;

    void announce(String msg) { message = msg; }

    void start() {
        if (running) return;
        running = true;
        new Thread(this, "beacon").start();
    }

    void stop() { running = false; }

    public void run() {
        DatagramSocket s = null;
        try {
            s = new DatagramSocket();
            s.setBroadcast(true);
            InetAddress all = InetAddress.getByName("255.255.255.255");
            while (running) {
                String m = message;
                if (m != null) {
                    byte[] b = m.getBytes("UTF-8");
                    try { s.send(new DatagramPacket(b, b.length, all, PORT)); } catch (Throwable t) {}
                }
                Thread.sleep(1000);
            }
        } catch (Throwable t) {
            Log.e("beacon", t);
        } finally {
            if (s != null) s.close();
        }
    }
}
