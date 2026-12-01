package app.arcus.transfer;

import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.*;

/** Local conversation history with nearby Arcus devices, private to this app. */
final class Chats {
    static final class Msg {
        String id, peer, kind, body; boolean out; long size, date; File file;
    }
    private final SQLiteDatabase db;
    private final File root;

    Chats(Context c) {
        db = c.openOrCreateDatabase("chats", 0, null);
        db.execSQL("CREATE TABLE IF NOT EXISTS messages(id TEXT, peer TEXT, outgoing INTEGER, kind TEXT, body TEXT, size INTEGER, path TEXT, date INTEGER, PRIMARY KEY(id,outgoing))");
        db.execSQL("CREATE INDEX IF NOT EXISTS by_peer ON messages(peer,date)");
        db.execSQL("CREATE TABLE IF NOT EXISTS contacts(peer TEXT PRIMARY KEY, name TEXT)");
        root = new File(c.getFilesDir(), "chats");
    }

    static String digest(String text) {
        try {
            StringBuilder b = new StringBuilder();
            for (byte x : MessageDigest.getInstance("SHA-256").digest(text.getBytes(StandardCharsets.UTF_8))) b.append(String.format(Locale.ROOT, "%02x", x));
            return b.toString();
        } catch (Exception e) { throw new IllegalStateException(e); }
    }

    /** Where an attachment of a message is kept: chats/<sha256(peer)>/<id>/<name>. */
    File attachment(String peer, String id, String name) {
        File dir = new File(new File(root, digest(peer)), id);
        dir.mkdirs();
        return new File(dir, name);
    }

    synchronized boolean add(String peer, String name, String id, boolean out, String kind, String body, long size, File file) {
        ContentValues v = new ContentValues();
        v.put("id", id); v.put("peer", peer); v.put("outgoing", out ? 1 : 0); v.put("kind", kind); v.put("body", body);
        v.put("size", size); v.put("path", file == null ? null : file.getAbsolutePath()); v.put("date", System.currentTimeMillis());
        boolean inserted = db.insertWithOnConflict("messages", null, v, SQLiteDatabase.CONFLICT_IGNORE) != -1;
        if (inserted) remember(peer, name);
        return inserted;
    }

    synchronized void remember(String peer, String name) {
        if (name == null || name.isEmpty()) return;
        ContentValues v = new ContentValues(); v.put("peer", peer); v.put("name", name);
        db.insertWithOnConflict("contacts", null, v, SQLiteDatabase.CONFLICT_REPLACE);
    }

    synchronized List<Msg> list(String peer) {
        List<Msg> out = new ArrayList<>();
        try (Cursor c = db.rawQuery("SELECT id,outgoing,kind,body,size,path,date FROM messages WHERE peer=? ORDER BY date", new String[]{peer})) {
            while (c.moveToNext()) {
                Msg m = new Msg(); m.id = c.getString(0); m.peer = peer; m.out = c.getInt(1) == 1; m.kind = c.getString(2);
                m.body = c.getString(3); m.size = c.getLong(4); m.file = c.isNull(5) ? null : new File(c.getString(5)); m.date = c.getLong(6);
                out.add(m);
            }
        }
        return out;
    }

    /** Contacts with history, name by peer id, for showing offline devices. */
    synchronized Map<String, String> contacts() {
        Map<String, String> out = new LinkedHashMap<>();
        try (Cursor c = db.rawQuery("SELECT peer,name FROM contacts ORDER BY name", null)) {
            while (c.moveToNext()) out.put(c.getString(0), c.getString(1));
        }
        return out;
    }

    synchronized void clear(String peer) {
        db.delete("messages", "peer=?", new String[]{peer});
        db.delete("contacts", "peer=?", new String[]{peer});
        delete(new File(root, digest(peer)));
    }

    private static void delete(File f) {
        File[] children = f.listFiles();
        if (children != null) for (File c : children) delete(c);
        f.delete();
    }

    static String kind(String name) {
        String n = name.toLowerCase(Locale.ROOT);
        if (n.matches(".*\\.(jpe?g|png|gif|webp|heic|bmp)$")) return "image";
        if (n.matches(".*\\.(mp4|mov|mkv|webm|3gp)$")) return "video";
        return "file";
    }
}
