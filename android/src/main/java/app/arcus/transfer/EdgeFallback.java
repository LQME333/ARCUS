package app.arcus.transfer;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SNIHostName;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLPeerUnverifiedException;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;

/**
 * Some home broadband in China hijacks the exact Cloudflare addresses DNS returns for workers.dev and answers
 * with a forged certificate. The rest of Cloudflare's 104.21.0.0/16 and 172.67.0.0/16 ranges serves the same
 * hostname, so after such a failure the request is retried through neighbouring addresses and a few fixed ones.
 * TLS still uses the real hostname for SNI and the certificate must be valid for it, so an intercepted
 * connection is never accepted. Same behaviour as the Mac, Windows and Linux apps.
 */
final class EdgeFallback {
    private static final String[] FIXED = {"104.21.48.1", "172.67.140.1", "104.21.1.1", "172.67.70.9"};
    /** The address that answered last time, used first until it fails. */
    static volatile String edge;

    /** Answers from 30 s after the first retry on are not waited for: the caller gets an error instead of a long hang. */
    private static final long BUDGET = 30000;

    /** Status and body of an answer; the body may be large (a file as base64), so it is kept as bytes. */
    static final class Reply {
        final int status; final byte[] body; final int length;
        Reply(int status, byte[] body, int length) { this.status = status; this.body = body; this.length = length; }
        String text() { return new String(body, 0, length, StandardCharsets.UTF_8); }
        boolean startsWith(String prefix) {
            byte[] p = prefix.getBytes(StandardCharsets.UTF_8);
            if (length < p.length) return false;
            for (int i = 0; i < p.length; i++) if (body[i] != p[i]) return false;
            return true;
        }
    }

    private EdgeFallback() {}

    static List<String> neighbours(String ip) {
        String[] p = ip.split("\\.");
        if (p.length != 4) return Collections.emptyList();
        List<String> out = new ArrayList<>();
        int last = Integer.parseInt(p[3]);
        for (int d : new int[]{1, -1, 2}) out.add(p[0] + "." + p[1] + "." + p[2] + "." + ((last - 1 + d + 254) % 254 + 1));
        return out;
    }

    /** Tries other Cloudflare addresses; remembers and returns the first that answers for our hostname. */
    static Reply retry(URL url, String token, byte[] body, int timeout) {
        Set<String> tried = new LinkedHashSet<>();
        List<String> candidates = new ArrayList<>();
        try {
            for (InetAddress a : InetAddress.getAllByName(url.getHost())) {
                if (a.getAddress().length != 4) continue;
                tried.add(a.getHostAddress());
                candidates.addAll(neighbours(a.getHostAddress()));
            }
        } catch (IOException ignored) {}
        Collections.addAll(candidates, FIXED);
        long start = System.nanoTime();
        for (String ip : candidates) {
            if (!tried.add(ip)) continue;
            if ((System.nanoTime() - start) / 1000000 > BUDGET) break; // unreachable addresses each wait out the connect timeout
            try {
                Reply reply = post(ip, url, token, body, timeout);
                if (reply.startsWith("error code: 10")) continue; // address does not serve this hostname
                edge = ip;
                return reply;
            } catch (IOException ignored) {}
        }
        edge = null;
        return null;
    }

    /** POSTs JSON through one IPv4 address with HTTP/1.1 over TLS, verifying the certificate for the URL's host. */
    static Reply post(String ip, URL url, String token, byte[] body, int timeout) throws IOException {
        String host = url.getHost();
        Socket raw = new Socket();
        raw.connect(new InetSocketAddress(InetAddress.getByAddress(host, parse(ip)), 443), 8000);
        raw.setSoTimeout(timeout);
        try (SSLSocket socket = (SSLSocket) ((SSLSocketFactory) SSLSocketFactory.getDefault()).createSocket(raw, host, 443, true)) {
            SSLParameters parameters = socket.getSSLParameters();
            parameters.setServerNames(Collections.singletonList(new SNIHostName(host)));
            parameters.setEndpointIdentificationAlgorithm("HTTPS");
            socket.setSSLParameters(parameters);
            socket.startHandshake();
            // The handshake already checked the name (endpoint identification); Android's verifier checks it again.
            boolean android = System.getProperty("java.vendor", "").contains("Android");
            if (android && !HttpsURLConnection.getDefaultHostnameVerifier().verify(host, socket.getSession())) throw new SSLPeerUnverifiedException(host);
            String head = "POST " + url.getFile() + " HTTP/1.1\r\nHost: " + host + "\r\nContent-Type: application/json\r\nAuthorization: Bearer " + token
                + "\r\nContent-Length: " + body.length + "\r\nAccept-Encoding: identity\r\nConnection: close\r\n\r\n";
            OutputStream out = socket.getOutputStream();
            out.write(head.getBytes(StandardCharsets.UTF_8));
            out.write(body);
            out.flush();
            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
            InputStream in = socket.getInputStream();
            byte[] buffer = new byte[65536];
            for (int n; (n = in.read(buffer)) > 0; ) bytes.write(buffer, 0, n);
            return parseReply(bytes.toByteArray());
        }
    }

    private static byte[] parse(String ip) throws IOException {
        String[] p = ip.split("\\.");
        if (p.length != 4) throw new IOException("address");
        byte[] out = new byte[4];
        for (int i = 0; i < 4; i++) out[i] = (byte) Integer.parseInt(p[i]);
        return out;
    }

    static Reply parseReply(byte[] raw) throws IOException {
        int split = -1;
        for (int i = 0; i + 3 < raw.length; i++) if (raw[i] == '\r' && raw[i + 1] == '\n' && raw[i + 2] == '\r' && raw[i + 3] == '\n') { split = i; break; }
        if (split < 0) throw new IOException("bad response");
        String[] lines = new String(raw, 0, split, StandardCharsets.ISO_8859_1).split("\r\n");
        String[] first = lines[0].split(" ");
        if (first.length < 2) throw new IOException("bad response");
        int status = Integer.parseInt(first[1]);
        boolean chunked = false;
        for (int i = 1; i < lines.length; i++) {
            String line = lines[i].toLowerCase(Locale.ROOT);
            if (line.startsWith("transfer-encoding:") && line.contains("chunked")) chunked = true;
        }
        int start = split + 4;
        byte[] body;
        if (!chunked) body = java.util.Arrays.copyOfRange(raw, start, raw.length);
        else {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            int i = start;
            while (i < raw.length) {
                int end = i;
                while (end + 1 < raw.length && !(raw[end] == '\r' && raw[end + 1] == '\n')) end++;
                String size = new String(raw, i, end - i, StandardCharsets.ISO_8859_1).split(";")[0].trim();
                int n = Integer.parseInt(size, 16);
                if (n == 0) break;
                int from = end + 2;
                if (from + n > raw.length) throw new IOException("bad response");
                out.write(raw, from, n);
                i = from + n + 2;
            }
            body = out.toByteArray();
        }
        return new Reply(status, body, body.length);
    }
}
