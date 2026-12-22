package android.content;

import java.io.*;
import android.net.Uri;
import java.util.*;

public class Context {
    public static final String WIFI_SERVICE="wifi";
    public final File dir;
    public final ContentResolver resolver=new ContentResolver();
    public final SharedPreferences p=new SharedPreferences();
    public final List<String> grants=Collections.synchronizedList(new ArrayList<>());
    public Context(File d) { dir=d; }
    public Context getApplicationContext() { return this; }
    public SharedPreferences getSharedPreferences(String n,int m) { return p; }
    public File getFilesDir() {
        File f=new File(dir,"files");
        f.mkdirs();
        return f;
    }
    public File getCacheDir() {
        File f=new File(dir,"cache");
        f.mkdirs();
        return f;
    }
    public File getNoBackupFilesDir() {
        File f=new File(dir,"no_backup");
        f.mkdirs();
        return f;
    }
    public ContentResolver getContentResolver() { return resolver; }
    public android.content.res.Resources getResources() { return new android.content.res.Resources(); }
    public Object getSystemService(String s) { return new android.net.wifi.WifiManager(); }
    public boolean stopService(Intent i) { return true; }
    public String getPackageName() { return "app.arcus.transfer"; }
    public void grantUriPermission(String p,Uri u,int f) { grants.add("+"+u); }
    public void revokeUriPermission(String p,Uri u,int f) { grants.add("-"+u); }
}
