package app.arcus.transfer;

import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.os.Build;

/** Notifications shown while Arcus receives in the background. */
final class Notify {
    private static int files;

    static void fileReceived(Context c, Link l, String name) {
        if (l.ui != null) { files = 0; return; }
        if (Build.VERSION.SDK_INT >= 33 &&
            c.checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) return;
        NotificationManager n = c.getSystemService(NotificationManager.class);
        n.createNotificationChannel(new NotificationChannel("events",
            l.tr("Received files", "Archivos recibidos", "收到的文件"), NotificationManager.IMPORTANCE_DEFAULT));
        files++;
        String text = files == 1 ? name :
            l.tr(files + " files received", files + " archivos recibidos", "已收到 " + files + " 个文件");
        PendingIntent open = PendingIntent.getActivity(c, 2,
            new Intent(c, Home.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        n.notify(2, new Notification.Builder(c, "events")
            .setContentTitle(l.tr("File received", "Archivo recibido", "已收到文件")).setContentText(text)
            .setSmallIcon(android.R.drawable.stat_sys_download_done).setContentIntent(open).setAutoCancel(true).build());
    }

    static void reset(Context c) {
        files = 0;
        c.getSystemService(NotificationManager.class).cancel(2);
    }
}
