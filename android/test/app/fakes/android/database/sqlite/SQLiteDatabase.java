package android.database.sqlite;

import android.database.*;
import android.content.ContentValues;

public class SQLiteDatabase {
    public void execSQL(String s) {}
    public Cursor rawQuery(String s,String[] a) { return new MatrixCursor(new String[0]); }
    public void beginTransaction() {}
    public void setTransactionSuccessful() {}
    public void endTransaction() {}
    public long insertWithOnConflict(String t,String n,ContentValues v,int c) { return 1; }
    public int delete(String t,String w,String[] a) { return 0; }
    public interface CursorFactory {}
}
