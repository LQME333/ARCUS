package app.arcus.transfer;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

/** Plain-Java checks of the Android client's logic that needs no device. */
public class LogicTest {
    static int failures, checks;
    static void check(boolean ok, String what) { checks++; if (!ok) { failures++; System.out.println("FAIL " + what); } }

    public static void main(String[] a) throws Exception {
        // Updater.newer
        check(Updater.newer("1.0.10", "1.0.9"), "1.0.10 > 1.0.9");
        check(!Updater.newer("1.0.5", "1.0.5"), "equal");
        check(Updater.newer("v1.0.6", "1.0.5"), "v prefix");
        check(!Updater.newer("1.0.4", "1.0.5"), "older");
        check(Updater.newer("1.1", "1.0.9"), "short");
        check(!Updater.newer("1.0", "1.0.0"), "1.0 == 1.0.0");
        check(Updater.newer("2.0.0-beta", "1.9.9"), "suffix");
        check(!Updater.newer("", "1.0.5"), "empty tag");
        check(!Updater.newer("garbage", "1.0.5"), "garbage tag");

        // WebDevices.fileName: never a path
        check(WebDevices.fileName("../shared_prefs/arcus.xml").equals("arcus.xml"), "traversal unix");
        check(WebDevices.fileName("..\\..\\x.txt").equals("x.txt"), "traversal windows");
        check(WebDevices.fileName("..").equals("file"), "dotdot");
        check(WebDevices.fileName("a/..").equals("file"), "trailing dotdot");
        check(WebDevices.fileName(null).equals("file"), "null");
        check(WebDevices.fileName("").equals("file"), "empty");
        check(WebDevices.fileName("照片 1.jpg").equals("照片 1.jpg"), "unicode kept");
        check(WebDevices.fileName("bad\u0001name").equals("bad_name"), "control char replaced");
        String longName = "长".repeat(100) + ".jpeg";
        String cut = WebDevices.fileName(longName);
        check(cut.endsWith(".jpeg") && cut.getBytes(StandardCharsets.UTF_8).length <= 200 && Link.validName(cut), "long name shortened: " + cut.length());
        check(WebDevices.fileName("a".repeat(300)).length() == 200, "long name without extension");
        check(WebDevices.fileName("😀".repeat(80)).equals("😀".repeat(50)), "no broken surrogate pairs");
        check(WebDevices.fileName(".bashrc").equals(".bashrc"), "dot file");
        check(WebDevices.fileName("x/ ").equals("file"), "blank after slash");

        // WebDevices.sendBody / writeData round trip, sizes 0..few and a large one, known and unknown size
        Random r = new Random(5);
        for (int size : new int[]{0, 1, 2, 3, 4, 5, 100, 65535, 65536, 65537, 1_000_003, 32 * 1024 * 1024}) {
            byte[] data = new byte[size]; r.nextBytes(data);
            for (boolean known : new boolean[]{true, false}) {
                byte[] body = WebDevices.sendBody("web-1", "id-1", "na\"me/1.bin", new ByteArrayInputStream(data), known ? size : -1);
                String text = new String(body, StandardCharsets.UTF_8);
                org.json.JSONObject head = new org.json.JSONObject(text.substring(0, text.indexOf("\"data\":\"") + 8) + "\"}");
                check(head.getString("to").equals("web-1") && head.getString("id").equals("id-1") && head.getString("body").isEmpty() && head.getString("file").equals("na\"me/1.bin"), "head " + size);
                check(text.endsWith("\"}"), "tail " + size);
                String b64 = text.substring(text.indexOf("\"data\":\"") + 8, text.length() - 2);
                check(b64.equals(Base64.getEncoder().encodeToString(data)), "base64 " + size + " known=" + known);
                // the answer of file-json for the same bytes decodes back to them
                byte[] answer = ("{\"data\":\"" + b64 + "\"}").getBytes(StandardCharsets.UTF_8);
                ByteArrayOutputStream out = new ByteArrayOutputStream();
                WebDevices.writeData(new EdgeFallback.Reply(200, answer, answer.length), out);
                check(Arrays.equals(out.toByteArray(), data), "writeData " + size);
            }
        }
        check(WebDevices.sendBody("p", "i", "f", new ByteArrayInputStream(new byte[32 * 1024 * 1024 + 1]), -1) == null, "unknown size over limit");
        check(WebDevices.sendBody("p", "i", "f", new ByteArrayInputStream(new byte[1]), 32L * 1024 * 1024 + 1) == null, "known size over limit");
        try { WebDevices.sendBody("p", "i", "f", new ByteArrayInputStream(new byte[10]), 20); check(false, "shorter file must fail"); }
        catch (IOException expected) { check(true, "shorter file fails"); }
        // writeData: buffer larger than the content (Bytes keeps spare room) and an escaped answer (fallback path)
        byte[] spare = Arrays.copyOf("{\"data\":\"aGVsbG8=\"}".getBytes(StandardCharsets.US_ASCII), 64);
        ByteArrayOutputStream o1 = new ByteArrayOutputStream();
        WebDevices.writeData(new EdgeFallback.Reply(200, spare, 18), o1);
        check(o1.toString("UTF-8").equals("hello"), "spare room");
        byte[] escaped = "{\"data\":\"a\\/8=\"}".getBytes(StandardCharsets.US_ASCII);
        ByteArrayOutputStream o2 = new ByteArrayOutputStream();
        WebDevices.writeData(new EdgeFallback.Reply(200, escaped, escaped.length), o2);
        check(Arrays.equals(o2.toByteArray(), Base64.getDecoder().decode("a/8=")), "escaped slash fallback");
        byte[] spaced = "{ \"data\" : \"aGk=\" }".getBytes(StandardCharsets.US_ASCII);
        ByteArrayOutputStream o3 = new ByteArrayOutputStream();
        WebDevices.writeData(new EdgeFallback.Reply(200, spaced, spaced.length), o3);
        check(o3.toString("UTF-8").equals("hi"), "spaces");

        // EdgeFallback
        check(EdgeFallback.neighbours("104.21.48.1").equals(Arrays.asList("104.21.48.2", "104.21.48.254", "104.21.48.3")), "neighbours low");
        check(EdgeFallback.neighbours("1.2.3.254").equals(Arrays.asList("1.2.3.1", "1.2.3.253", "1.2.3.2")), "neighbours high");
        EdgeFallback.Reply plain = EdgeFallback.parseReply("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}".getBytes(StandardCharsets.ISO_8859_1));
        check(plain.status == 200 && plain.text().equals("{}"), "parse plain");
        EdgeFallback.Reply chunked = EdgeFallback.parseReply("HTTP/1.1 403 Forbidden\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nerror\r\n9\r\n code: 10\r\n0\r\n\r\n".getBytes(StandardCharsets.ISO_8859_1));
        check(chunked.status == 403 && chunked.text().equals("error code: 10") && chunked.startsWith("error code: 10"), "parse chunked");
        check(!new EdgeFallback.Reply(200, "err".getBytes(), 3).startsWith("error"), "startsWith short");

        // Link.validName (received file names)
        check(!Link.validName("../x") && !Link.validName("a\\b") && !Link.validName("..") && !Link.validName("."), "validName rejects paths");
        check(Link.validName("报告 (1).pdf"), "validName unicode");
        check(!Link.validName("x".repeat(221)), "validName length");

        // Qr: the pairing link encodes (decoded separately with macOS Vision)
        boolean[][] m = Qr.encode("https://arcus-transfer.arcus-lqme.workers.dev/#pair=12345678");
        check(m != null && m.length == 33, "qr version 4 for the pairing link: " + (m == null ? -1 : m.length));

        check(Link.validName("👨\u200d👩\u200d👧 ❤\ufe0f.jpg") && Link.validName("a\u200cb.txt"), "joiners and variation selectors are valid");
        for (int c : new int[]{0x202a, 0x202e, 0x2066, 0x2069, 0x7f, 0x85, 0x0a}) check(!Link.validName("a" + (char) c + "b.txt"), "refused U+" + Integer.toHexString(c));
        check(WebDevices.fileName("a\u202egpj.exe").equals("agpj.exe") && WebDevices.fileName("a\u0085b.txt").equals("a_b.txt"), "marks removed when shortening or saving");
        String shortened = WebDevices.fileName("长".repeat(84) + ".jpg");check(shortened.endsWith(".jpg") && Link.validName(shortened), "255-byte name shortened for others");
        // A very long pairing address still encodes, and too much text is refused instead of failing
        check(Qr.encode("x".repeat(2331)) != null && Qr.encode("x".repeat(2331)).length == 177, "qr version 40");
        check(Qr.encode("x".repeat(2332)) == null, "qr too long");
        check(WebDevices.fileName("家人👨\u200d👩.jpg".replaceAll("\\p{Cf}", "")).equals("家人👨👩.jpg"), "invisible characters the service refuses");
        System.out.println(checks + " checks, " + failures + " failures");
        if (failures > 0) System.exit(1);
    }
}
