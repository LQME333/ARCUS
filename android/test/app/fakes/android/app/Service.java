package android.app;

import android.content.*;
import android.os.*;

public class Service extends ContextWrapper {
    public boolean stopped;
    public Context on;
    public Service() { super(null); }
    public final void stopSelf() { stopped=true; }
    public void onDestroy() {}
    public int onStartCommand(Intent i,int f,int d) { return 0; }
    public IBinder onBind(Intent i) { return null; }
    public final void startForeground(int i,Notification n) {}
    public Context getApplicationContext() { return on; }
    public Object getSystemService(String s) { return on.getSystemService(s); }
    public ComponentName startForegroundService(Intent i) { return on.startForegroundService(i); }
    public Resources0 r() { return null; }
    public static class Resources0 {}
}
