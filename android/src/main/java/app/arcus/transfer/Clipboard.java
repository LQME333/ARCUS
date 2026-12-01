package app.arcus.transfer;

import org.json.JSONObject;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.*;

final class Clipboard {
    private static final int PORT = 53318;
    private static final int LIMIT = 1024 * 1024;
    private final Link link;
    private final Map<String, Socket> connected = new ConcurrentHashMap<>();
    private final Map<String, Socket> pending = new ConcurrentHashMap<>();
    private final ExecutorService io = new ThreadPoolExecutor(0, 12, 30, TimeUnit.SECONDS, new SynchronousQueue<>());
    private volatile ServerSocket server;

    Clipboard(Link link) { this.link = link; }

    synchronized void update() {
        if (link.ui == null || !link.prefs.getBoolean("clipboard", false)) {
            stop();
            return;
        }
        if (server == null) {
            try {
                ServerSocket listener = new ServerSocket();
                listener.setReuseAddress(true);
                listener.bind(new InetSocketAddress(PORT));
                server = listener;
                new Thread(() -> accept(listener), "Arcus clipboard").start();
            } catch (IOException ignored) { return; }
        }
        connected.forEach((id, socket) -> {
            Link.Peer peer = link.peers.get(id);
            if (peer == null || !peer.host.equals(socket.getInetAddress().getHostAddress())) close(socket);
        });
        link.peers.forEach((id, peer) -> {
            if (link.fingerprint.compareTo(id) >= 0 || connected.containsKey(id)) return;
            Socket socket = new Socket();
            if (pending.putIfAbsent(id, socket) != null) { close(socket); return; }
            try {
                io.execute(() -> {
                    try {
                        socket.connect(new InetSocketAddress(peer.host, PORT), 3000);
                        run(socket, id);
                    } catch (Exception ignored) {
                        close(socket);
                    } finally { pending.remove(id, socket); }
                });
            } catch (RejectedExecutionException e) {
                pending.remove(id, socket);
                close(socket);
            }
        });
    }

    synchronized void stop() {
        if (server != null) {
            try { server.close(); } catch (IOException ignored) {}
            server = null;
        }
        pending.values().forEach(Clipboard::close);
        connected.values().forEach(Clipboard::close);
        pending.clear();
        connected.clear();
    }

    private void accept(ServerSocket listener) {
        while (!listener.isClosed()) {
            try {
                Socket socket = listener.accept();
                if (!Link.local(socket.getInetAddress())) { close(socket); continue; }
                try { io.execute(() -> run(socket, null)); }
                catch (RejectedExecutionException e) { close(socket); }
            } catch (IOException ignored) { break; }
        }
    }

    private void run(Socket socket, String expected) {
        String id = null;
        try (Socket wire = socket) {
            wire.setSoTimeout(5000);
            wire.setKeepAlive(true);
            write(wire, new JSONObject().put("type", "hello").put("fingerprint", link.fingerprint));
            DataInputStream input = new DataInputStream(wire.getInputStream());
            JSONObject hello = read(input);
            id = hello.optString("fingerprint");
            Link.Peer peer = link.peers.get(id);
            boolean validDirection = expected == null ? id.compareTo(link.fingerprint) < 0 : expected.equals(id);
            if (server == null || !hello.optString("type").equals("hello") || !validDirection ||
                peer == null || !peer.host.equals(wire.getInetAddress().getHostAddress()) ||
                connected.putIfAbsent(id, wire) != null) return;
            wire.setSoTimeout(0);
            while (!wire.isClosed()) {
                JSONObject frame = read(input);
                String content = frame.optString("content");
                Home home = link.ui;
                if (home != null && connected.get(id) == wire && frame.optString("type").equals("clipboard") &&
                    hash(content).equals(frame.optString("hash"))) home.applyClipboard(content);
            }
        } catch (Exception ignored) {
        } finally {
            if (id != null) connected.remove(id, socket);
        }
    }

    void send(String content) {
        if (connected.isEmpty()) return;
        link.jobs.execute(() -> {
            try {
                JSONObject message = new JSONObject().put("type", "clipboard").put("content", content)
                    .put("hash", hash(content)).put("timestamp", System.currentTimeMillis());
                if (bytes(message).length > LIMIT) {
                    link.report(link.tr("Clipboard text exceeds 1 MiB", "El texto supera 1 MiB", "剪贴板文本超过 1 MiB"));
                    return;
                }
                for (Socket wire : connected.values()) {
                    try { write(wire, message); } catch (Exception e) { close(wire); }
                }
            } catch (Exception ignored) {}
        });
    }

    private static JSONObject read(DataInputStream input) throws Exception {
        int size = input.readInt();
        if (size < 1 || size > LIMIT) throw new IOException("Invalid clipboard frame");
        return new JSONObject(new String(Link.read(input, size), StandardCharsets.UTF_8));
    }

    private static byte[] bytes(JSONObject frame) {
        return frame.toString().getBytes(StandardCharsets.UTF_8);
    }

    private static void write(Socket socket, JSONObject frame) throws IOException {
        byte[] data = bytes(frame);
        synchronized (socket) {
            DataOutputStream output = new DataOutputStream(socket.getOutputStream());
            output.writeInt(data.length);
            output.write(data);
            output.flush();
        }
    }

    private static String hash(String content) throws Exception {
        byte[] digest = MessageDigest.getInstance("SHA-256").digest(content.getBytes(StandardCharsets.UTF_8));
        StringBuilder hash = new StringBuilder(16);
        for (int i = 0; i < 8; i++) hash.append(String.format(Locale.ROOT, "%02x", digest[i] & 255));
        return hash.toString();
    }

    private static void close(Socket socket) {
        try { socket.close(); } catch (IOException ignored) {}
    }
}
