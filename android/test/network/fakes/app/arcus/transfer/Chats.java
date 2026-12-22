package app.arcus.transfer;

import java.io.*;
import java.util.*;

class Chats {
    static class Msg {
        String peer,id,kind,body;
        boolean out;
        File file;
        long size;
    }
    final List<Msg> all=new java.util.concurrent.CopyOnWriteArrayList<>();
    final File root;
    boolean full;
    Chats(android.content.Context c) { root=new File(c.getFilesDir(),"chats"); }
    File attachment(String p,String id,String n) {
        File d=new File(new File(root,p),id);
        if(!full)d.mkdirs();
        return new File(d,n);
    }
    boolean add(String p,String name,String id,boolean out,String kind,String body,long size,File f) {
        for(Msg m:all)if(m.id.equals(id)&&m.out==out)return false;
        Msg m=new Msg();
        m.peer=p;
        m.id=id;
        m.out=out;
        m.kind=kind;
        m.body=body;
        m.size=size;
        m.file=f;
        all.add(m);
        return true;
    }
    Map<String,String> contacts() { return new HashMap<>(); }
    static void delete(File f) {}
    static String kind(String n) { return "file"; }
}
