package app.arcus.transfer;
import android.content.*;
import android.net.Uri;
import android.provider.*;
import java.io.*;

final class Storage {
    /**
     * Type to create a document with. The system keeps the extension apart only when it belongs to the type, so with
     * a plain "application/octet-stream" the second photo.jpg became "photo.jpg (1)", which no app opens.
     */
    static String type(String name){
        int dot=name.lastIndexOf('.');String type=dot<0?null:android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substring(dot+1).toLowerCase(java.util.Locale.ROOT));
        return type==null?"application/octet-stream":type;
    }
    /** Since Android 10 "w" keeps the end of a longer file that is overwritten; "wt" empties it first. */
    private static OutputStream open(ContentResolver resolver,Uri dest)throws IOException{
        try{return resolver.openOutputStream(dest,"wt");}
        catch(FileNotFoundException|RuntimeException e){return resolver.openOutputStream(dest,"w");}
    }
    static void export(Context c, File file, Uri dest)throws IOException {
        try(InputStream in=new FileInputStream(file);OutputStream out=open(c.getContentResolver(),dest)){
            if(out==null)throw new IOException("Cannot open destination");
            Link.copy(in,out,file.length());
        }
        if(!file.delete())throw new IOException("Cannot clear inbox");
    }
    /** Copies a file the app keeps (for example a chat attachment) to a place the user picked. */
    static void copyOut(Context c, File file, Uri dest)throws IOException {
        try(InputStream in=new FileInputStream(file);OutputStream out=open(c.getContentResolver(),dest)){
            if(out==null)throw new IOException("Cannot open destination");
            Link.copy(in,out,file.length());
        }
    }
    static void save(Context c,SharedPreferences p,File file)throws IOException{
        String tree=p.getString("tree","");ContentResolver resolver=c.getContentResolver();Uri dest;
        if(tree.isEmpty()){
            ContentValues values=new ContentValues();values.put(MediaStore.Downloads.DISPLAY_NAME,file.getName());
            values.put(MediaStore.Downloads.RELATIVE_PATH,"Download/Arcus");values.put(MediaStore.Downloads.IS_PENDING,1);
            dest=resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI,values);
        }else{
            Uri t=Uri.parse(tree);
            Uri parent=DocumentsContract.buildDocumentUriUsingTree(t,DocumentsContract.getTreeDocumentId(t));
            dest=DocumentsContract.createDocument(resolver,parent,type(file.getName()),file.getName());
        }
        if(dest==null)throw new IOException("Cannot create file");
        try{
            try(InputStream in=new FileInputStream(file);OutputStream out=open(resolver,dest)){
                if(out==null)throw new IOException("Cannot open destination");Link.copy(in,out,file.length());
            }
            if(tree.isEmpty()){ContentValues v=new ContentValues();v.put(MediaStore.Downloads.IS_PENDING,0);
                if(resolver.update(dest,v,null,null)!=1)throw new IOException("Cannot publish");}
        }catch(Exception e){try{resolver.delete(dest,null,null);}catch(Exception ignored){}throw new IOException(e);}
        if(!file.delete())throw new IOException("Cannot clear inbox");
    }
}
