package android.database;

public class Cursor implements AutoCloseable {
    String n;
    Long s;
    public Cursor(String n,Long s) {
        this.n=n;
        this.s=s;
    }
    public boolean moveToFirst() { return true; }
    public boolean isNull(int i) { return i==0?n==null:s==null; }
    public String getString(int i) { return n; }
    public long getLong(int i) { return s; }
    public void close() {}
}
