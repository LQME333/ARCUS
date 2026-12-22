package app.arcus.transfer;

import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.os.Build;

/** Notifications shown while Arcus receives in the background. */
final class Notify {
    private static int files;

    static synchronized void fileReceived(Context c, Link l, String name) {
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
            .setSmallIcon(R.drawable.arcus_notification).setContentIntent(open).setAutoCancel(true).build());
    }

    /** A chat message or attachment from a nearby device while Arcus is in the background. */
    static void message(Context c, Link l, String peer, String from, String text) {
        if (l.ui != null) return;
        if (Build.VERSION.SDK_INT >= 33 &&
            c.checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) return;
        NotificationManager n = c.getSystemService(NotificationManager.class);
        n.createNotificationChannel(new NotificationChannel("messages",
            l.tr("Messages", "Mensajes", "消息"), NotificationManager.IMPORTANCE_HIGH));
        // Opens this conversation (one pending intent per device, so each keeps its own target).
        PendingIntent open = PendingIntent.getActivity(c, 1000 + Math.floorMod(peer.hashCode(), 100000),
            new Intent(c, Home.class).putExtra("openChat", peer).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        String preview = text.length() > 120 ? text.substring(0, 119) + "…" : text;
        n.notify(id(peer), new Notification.Builder(c, "messages")
            .setContentTitle(from).setContentText(preview).setStyle(new Notification.BigTextStyle().bigText(preview))
            .setSmallIcon(R.drawable.arcus_notification).setContentIntent(open).setAutoCancel(true).build());
    }

    private static int id(String peer) { return 100 + Math.floorMod(peer.hashCode(), 900); }
    /** The conversation was opened: its notification has nothing new to say. */
    static void opened(Context c, String peer) { c.getSystemService(NotificationManager.class).cancel(id(peer)); }

    static void reset(Context c) {
        files = 0;
        c.getSystemService(NotificationManager.class).cancel(2);
    }
}
