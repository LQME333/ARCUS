package app.arcus.transfer;

import java.net.*;
import java.nio.charset.StandardCharsets;
import org.json.*;

/** Arcus shares its port and discovery group with LocalSend, and only talks to Arcus devices. */
public class ArcusOnlyTest {
    static Link a;
    static JSONObject device(String version, String protocol, String fingerprint) throws Exception {
        return new JSONObject().put("alias", "MBA").put("version", version).put("deviceModel", "macOS").put("deviceType", "desktop")
            .put("fingerprint", fingerprint).put("port", 45999).put("protocol", protocol).put("download", false);
    }
    static int post(String route, JSONObject body) throws Exception {
        try (Socket s = new Socket("127.0.0.1", a.httpPort)) {
            s.setSoTimeout(5000);
            byte[] b = body.toString().getBytes(StandardCharsets.UTF_8);
            s.getOutputStream().write(("POST /api/localsend/v2/" + route + " HTTP/1.1\r\nContent-Length: " + b.length + "\r\n\r\n").getBytes());
            s.getOutputStream().write(b);
            return LinkTest.code(s);
        }
    }
    static JSONObject offer(JSONObject info) throws Exception {
        JSONObject file = new JSONObject().put("id", "f").put("fileName", "a.txt").put("size", 2).put("fileType", "text/plain");
        return new JSONObject().put("info", info).put("files", new JSONObject().put("f", file));
    }
    public static void main(String[] args) throws Exception {
        a = LinkTest.device();
        InetAddress local = InetAddress.getByName("127.0.0.1");
        for (JSONObject other : new JSONObject[]{device("2.2", "https", "AB".repeat(32)), device("2.0", "http", "localsend-http")}) {
            String what = other.getString("version") + " " + other.getString("protocol");
            LinkTest.check(post("register", other) == 403, "LocalSend " + what + ": register is refused");
            LinkTest.check(a.remember(local, other) == null && a.peers.isEmpty(), "LocalSend " + what + ": not listed");
            LinkTest.check(post("prepare-upload", offer(other)) == 403 && a.ui.asked.isEmpty(),
                "LocalSend " + what + ": its files are refused without asking");
        }
        // Every published Arcus says this about itself.
        JSONObject arcus = device("2.0", "http", "arcus-1.0.0").put("arcusChat", true);
        LinkTest.check(post("register", arcus) == 200 && a.peers.containsKey("arcus-1.0.0"), "an Arcus device is listed");
        System.exit(LinkTest.done());
    }
}
