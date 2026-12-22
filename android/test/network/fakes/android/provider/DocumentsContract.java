package android.provider;

import android.net.Uri;
import android.content.ContentResolver;

public class DocumentsContract {
    public static String lastType;
    public static String getTreeDocumentId(Uri u) { return "t"; }
    public static Uri buildDocumentUriUsingTree(Uri u,String s) { return u; }
    public static Uri createDocument(ContentResolver r,Uri p,String type,String name) {
        lastType=type;
        return Uri.parse(p+"/"+name);
    }
}
