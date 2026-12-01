package app.arcus.transfer;
import android.app.*;
import android.content.*;
import android.os.*;

public final class Reception extends Service {
    static volatile long deadline;
    final Handler handler=new Handler(Looper.getMainLooper());
    final Runnable finish=this::stopSelf;
    @Override public int onStartCommand(Intent i,int flags,int id){
        Link l=Link.get(this);if(i==null||!l.prefs.getBoolean("auto",false)||"stop".equals(i.getAction())){stopSelf();return START_NOT_STICKY;}
        int min=i.getIntExtra("minutes",15);handler.removeCallbacks(finish);
        deadline=min==0?-1:SystemClock.elapsedRealtime()+min*60000L;
        NotificationManager n=getSystemService(NotificationManager.class);
        n.createNotificationChannel(new NotificationChannel("receive","Arcus",NotificationManager.IMPORTANCE_LOW));
        PendingIntent home=PendingIntent.getActivity(this,0,new Intent(this,Home.class),PendingIntent.FLAG_IMMUTABLE);
        PendingIntent stop=PendingIntent.getService(this,1,new Intent(this,Reception.class).setAction("stop"),PendingIntent.FLAG_IMMUTABLE);
        String title=l.tr("Background reception","Recepción en segundo plano","后台接收");
        startForeground(1,new Notification.Builder(this,"receive").setContentTitle("Arcus").setContentText(title)
            .setSmallIcon(R.drawable.arcus_notification).setContentIntent(home).setOngoing(true)
            .addAction(new Notification.Action.Builder(null,l.tr("Stop","Finalizar","提前结束"),stop).build()).build());
        if(min>0)handler.postDelayed(finish,min*60000L);
        l.background=true;l.start();l.web.start();l.changed();return START_NOT_STICKY;
    }
    @Override public void onDestroy(){handler.removeCallbacks(finish);deadline=0;Link l=Link.get(this);l.background=false;if(l.ui==null)l.web.stop();l.idle();l.changed();super.onDestroy();}
    @Override public IBinder onBind(Intent i){return null;}
}
