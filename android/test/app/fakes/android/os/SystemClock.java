package android.os;

public class SystemClock {
    public static long elapsedRealtime() { return 1000000+Handler.now; }
    public static long uptimeMillis() { return elapsedRealtime(); }
}
