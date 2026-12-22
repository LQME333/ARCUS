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

    public static void main(String[] args) throws Exception {
        String list = "[{'id':'web-1','name':'Chrome','online':true,'seen':1}]";
        check(list, list.replace("'seen':1", "'seen':2"), true, "seen again: nothing to draw");
        check(list, list.replace("true", "false"), false, "went offline");
        check(list, list.replace("Chrome", "Safari"), false, "renamed");
        check(list, "[]", false, "removed");
        System.out.println(checks + " checks, " + failures + " failures");
        System.exit(failures);
    }
}
