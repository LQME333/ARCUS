package android.app;

import android.content.*;
import java.util.*;

public class Activity extends android.view.ContextThemeWrapper {
    public static final int RESULT_OK=-1,RESULT_CANCELED=0;
    public static Context on;
    public final List<Intent> launched=new ArrayList<>();
    public boolean gone;
    public void startActivityForResult(Intent i,int r) { launched.add(i); }
    protected void onActivityResult(int q,int r,Intent d) {}
    public boolean isDestroyed() { return gone; }
    public Context getApplicationContext() { return on; }
    public ContentResolver getContentResolver() { return on.getContentResolver(); }
    public android.content.res.Resources getResources() { return on.getResources(); }
    public boolean hasWindowFocus() { return true; }
    public Object getSystemService(String s) { return on.getSystemService(s); }
    public Object getSystemService(Class c) { return on.getSystemService(""); }
}
