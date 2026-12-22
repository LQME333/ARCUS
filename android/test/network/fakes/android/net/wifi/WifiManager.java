package android.net.wifi;

public class WifiManager {
    public class MulticastLock {
        public void acquire() {}
        public void release() {}
        public boolean isHeld() { return true; }
    }
    public MulticastLock createMulticastLock(String s) { return new MulticastLock(); }
}
