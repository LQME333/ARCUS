package android.content;

import java.io.*;
import android.net.Uri;
import android.database.Cursor;
import java.util.*;

public class ContentResolver {
    public static class F {
        public String name;
        public Long size;
        public byte[] data;
        public boolean gone;
    }
    public final Map<String,F> files=new HashMap<>();
    public volatile String mode;
    public Uri add(String key,String name,Long size,byte[] data) {
        F f=new F();
        f.name=name;
        f.size=size;
        f.data=data;
        files.put(key,f);
        return Uri.parse(key);
    }
    public Cursor query(Uri u,String[] p,String s,String[] a,String o) {
        F f=files.get(u.toString());
        if(f==null)return null;
        return new Cursor(f.name,f.size);
    }
    public String getType(Uri u) { return null; }
    public InputStream openInputStream(Uri u)throws FileNotFoundException {
        F f=files.get(u.toString());
        if(f==null||f.gone)throw new FileNotFoundException("content://x: No such file");
        return new ByteArrayInputStream(f.data);
    }
    public OutputStream openOutputStream(Uri u,String m)throws FileNotFoundException {
        mode=m;
        return new FileOutputStream(u.toString(),!m.contains("t"));
    }
    public android.os.ParcelFileDescriptor openFileDescriptor(Uri u,String m)throws FileNotFoundException {
        F f=files.get(u.toString());
        return new android.os.ParcelFileDescriptor(f.size==null&&f.data.length%2==1?-1:f.data.length);
    }
    public Uri insert(Uri u,ContentValues v) { return null; }
    public int update(Uri u,ContentValues v,String s,String[] a) { return 1; }
    public int delete(Uri u,String s,String[] a) { return 1; }
}
