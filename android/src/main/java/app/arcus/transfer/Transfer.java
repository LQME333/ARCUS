package app.arcus.transfer;
import android.app.*;
import android.content.*;
import android.os.*;

/**
 * Keeps Arcus running while files are still being sent or received after the user leaves the app or locks the phone:
 * Android freezes apps in the background, which stopped the transfer. Ends by itself with the transfer, or as soon as
 * Arcus is on screen again.
 */
public final class Transfer extends Service {
    private final Handler handler=new Handler(Looper.getMainLooper());
    private final Runnable watch=this::watch;
    /** Called when the screen closes; background reception already keeps Arcus running by itself. */
    static void keep(Context c,Link l){
        if(l.background||!l.transferring())return;
        try{c.startForegroundService(new Intent(c,Transfer.class));}catch(RuntimeException ignored){}
    }
    @Override public int onStartCommand(Intent i,int flags,int id){
        Link l=Link.get(this);
        NotificationManager n=getSystemService(NotificationManager.class);
        n.createNotificationChannel(new NotificationChannel("receive","Arcus",NotificationManager.IMPORTANCE_LOW));
        PendingIntent home=PendingIntent.getActivity(this,0,new Intent(this,Home.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_SINGLE_TOP),PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
        try{startForeground(3,new Notification.Builder(this,"receive").setContentTitle("Arcus").setContentText(l.tr("Transferring files…","Transfiriendo archivos…","正在传输文件…"))
            .setSmallIcon(R.drawable.arcus_notification).setContentIntent(home).setOngoing(true).build());}
        catch(RuntimeException e){stopSelf();return START_NOT_STICKY;}
        handler.removeCallbacks(watch);handler.postDelayed(watch,1000);
        return START_NOT_STICKY;
    }
    private void watch(){
        Link l=Link.get(this);
        if(l.ui!=null||l.background||!l.transferring())stopSelf();else handler.postDelayed(watch,1000);
    }
    @Override public void onDestroy(){handler.removeCallbacks(watch);super.onDestroy();}
    @Override public IBinder onBind(Intent i){return null;}
}
