package android.webkit;

public class MimeTypeMap {
    public static MimeTypeMap getSingleton() { return new MimeTypeMap(); }
    public String getMimeTypeFromExtension(String e) {
        return e.equals("jpg")||e.equals("jpeg")?"image/jpeg":e.equals("pdf")?"application/pdf":null;
    }
}
