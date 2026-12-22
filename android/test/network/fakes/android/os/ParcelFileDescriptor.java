package android.os;

public class ParcelFileDescriptor implements AutoCloseable {
    long n;
    public ParcelFileDescriptor(long n) { this.n=n; }
    public long getStatSize() { return n; }
    public void close() {}
}
