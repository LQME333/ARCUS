package android.net;

import java.net.*;

public class Uri {
    final String s;
    Uri(String s) { this.s=s; }
    public static Uri parse(String s) { return new Uri(s); }
    public String toString() { return s; }
    public int hashCode() { return s.hashCode(); }
    public boolean equals(Object o) { return o instanceof Uri&&((Uri)o).s.equals(s); }
    public String getPath() {
        int q=s.indexOf('?');
        return q<0?s:s.substring(0,q);
    }
    public static String encode(String v) { return URLEncoder.encode(v,java.nio.charset.StandardCharsets.UTF_8); }
    public String getQueryParameter(String k) {
        int q=s.indexOf('?');
        if(q<0)return null;
        for(String p:s.substring(q+1).split("&")) {
            int e=p.indexOf('=');
            if(e>0&&p.substring(0,e).equals(k))return URLDecoder.decode(p.substring(e+1),java.nio.charset.StandardCharsets.UTF_8);
        }
        return null;
    }
}
