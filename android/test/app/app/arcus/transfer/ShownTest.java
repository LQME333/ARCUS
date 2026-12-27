package app.arcus.transfer;

import org.json.JSONArray;

/** The list of web devices is drawn again only when something visible changed. */
public class ShownTest {
    static int checks, failures;
    static void check(String before, String after, boolean same, String what) throws Exception {
        boolean ok = WebDevices.shown(new JSONArray(before)).equals(WebDevices.shown(new JSONArray(after))) == same;
        checks++;
        if (!ok) failures++;
        System.out.println((ok ? "ok   " : "FAIL ") + what);
    }

    static void expect(String got, String wanted, String what) {
        checks++;
        boolean ok = java.util.Objects.equals(got, wanted);
        if (!ok) failures++;
        System.out.println((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": " + got));
    }

    public static void main(String[] args) throws Exception {
        String list = "[{'id':'web-1','name':'Chrome','online':true,'seen':1}]";
        check(list, list.replace("'seen':1", "'seen':2"), true, "seen again: nothing to draw");
        check(list, list.replace("true", "false"), false, "went offline");
        check(list, list.replace("Chrome", "Safari"), false, "renamed");
        check(list, "[]", false, "removed");
        // Only the exact address of the QR code of Arcus Web counts; the browser's name stays on one short line.
        String site = "https://arcus-transfer.arcus-lqme.workers.dev", id = "AbCdEfGhIjKlMnOpQr_-12";
        expect(WebDevices.linkIn(site + "/link#" + id), id, "the link of a QR code");
        for (String wrong : new String[]{null, "", site + "/link", site + "/link#" + id + "x", site + "/link#" + id + "\n", site + "/#pair=12345678", site + ".evil.com/link#" + id,
            site.replace("https", "http") + "/link#" + id, site.replace("arcus-transfer.", "arcus-transfer-") + "/link#" + id, site.replace("https://", "https://x@evil.com/") + "/link#" + id})
            expect(WebDevices.linkIn(wrong), null, "not a link: " + wrong);
        expect(WebDevices.browser("Chrome · Windows"), "Chrome · Windows", "a normal name");
        expect(WebDevices.browser(" a\n\nb\u202e\u200b c\u2028d "), "a b c d", "a name on several lines");
        expect(WebDevices.browser("\n"), "Web", "no name");
        expect(WebDevices.browser("\uD83D\uDE00".repeat(50)), "\uD83D\uDE00".repeat(40) + "…", "a very long name");
        System.out.println(checks + " checks, " + failures + " failures");
        System.exit(failures);
    }
}
