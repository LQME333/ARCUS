package app.arcus.transfer;

class WebDevices {
    WebDevices(Link l) {}
    boolean working() { return false; }
    void start() {}
    void stop() {}
    static String fileName(String n) {
        return n==null?"file":n.replaceAll("[/\\\\]","_").substring(0,Math.min(40,n.length()));
    }
}
