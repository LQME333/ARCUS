package app.arcus.transfer;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;

/** Read-only access to conversation attachments and pasted files, so other apps can open, paste and share them.
 *  Not exported: an app only gets a file when Arcus grants it (open, share, or the clipboard after Copy). */
public final class Files extends ContentProvider {
    static final String AUTHORITY = "app.arcus.transfer.files";

    /** content:// address of a file inside the app's private files or cache folder. */
    static Uri uri(Context c, File f) {
        try {
            String path = f.getCanonicalPath(), files = c.getFilesDir().getCanonicalPath(), cache = c.getCacheDir().getCanonicalPath();
            String root, rest;
            if (path.startsWith(files + "/")) { root = "files"; rest = path.substring(files.length() + 1); }
            else if (path.startsWith(cache + "/")) { root = "cache"; rest = path.substring(cache.length() + 1); }
            else throw new IllegalArgumentException("outside app storage");
            Uri.Builder b = new Uri.Builder().scheme("content").authority(AUTHORITY).appendPath(root);
            for (String part : rest.split("/")) b.appendPath(part);
            return b.build();
        } catch (IOException e) { throw new IllegalArgumentException(e); }
    }

    private File file(Uri uri) throws FileNotFoundException {
        Context c = getContext();
        java.util.List<String> parts = uri.getPathSegments();
        if (c == null || parts.size() < 2) throw new FileNotFoundException();
        File base = parts.get(0).equals("files") ? c.getFilesDir() : parts.get(0).equals("cache") ? c.getCacheDir() : null;
        if (base == null) throw new FileNotFoundException();
        File f = base;
        for (String part : parts.subList(1, parts.size())) f = new File(f, part);
        try {
            if (!f.getCanonicalPath().startsWith(base.getCanonicalPath() + "/") || !f.isFile()) throw new FileNotFoundException();
        } catch (IOException e) { throw new FileNotFoundException(); }
        return f;
    }

    @Override public boolean onCreate() { return true; }

    @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        if (!"r".equals(mode)) throw new SecurityException("read only");
        return ParcelFileDescriptor.open(file(uri), ParcelFileDescriptor.MODE_READ_ONLY);
    }

    @Override public Cursor query(Uri uri, String[] projection, String selection, String[] args, String order) {
        File f;
        try { f = file(uri); } catch (FileNotFoundException e) { return null; }
        if (projection == null) projection = new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE};
        MatrixCursor c = new MatrixCursor(projection, 1);
        Object[] row = new Object[projection.length];
        for (int i = 0; i < projection.length; i++) {
            if (OpenableColumns.DISPLAY_NAME.equals(projection[i])) row[i] = f.getName();
            else if (OpenableColumns.SIZE.equals(projection[i])) row[i] = f.length();
        }
        c.addRow(row);
        return c;
    }

    @Override public String getType(Uri uri) {
        String name = uri.getLastPathSegment();
        return name == null ? "application/octet-stream" : Link.mimeFor(name);
    }

    @Override public Uri insert(Uri uri, ContentValues values) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri uri, String selection, String[] args) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri uri, ContentValues values, String selection, String[] args) { throw new UnsupportedOperationException(); }
}
