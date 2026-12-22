package android.content;

import java.util.*;

public class Intent {
    public static final String ACTION_CREATE_DOCUMENT="create",EXTRA_TITLE="title",EXTRA_ALLOW_MULTIPLE="m",ACTION_OPEN_DOCUMENT="open",CATEGORY_OPENABLE="o";
    public Class<?> c;
    String action;
    public final Map<String,Object> x=new HashMap<>();
    public android.net.Uri data;
    public Intent() {}
    public Intent(String a) { action=a; }
    public Intent(Context k,Class<?> c) { this.c=c; }
    public Intent setType(String t) { return this; }
    public Intent addCategory(String t) { return this; }
    public Intent setAction(String a) {
        action=a;
        return this;
    }
    public String getAction() { return action; }
    public Intent addFlags(int f) { return this; }
    public Intent putExtra(String k,String v) {
        x.put(k,v);
        return this;
    }
    public Intent putExtra(String k,boolean v) {
        x.put(k,v);
        return this;
    }
    public Intent putExtra(String k,int v) {
        x.put(k,v);
        return this;
    }
    public String getStringExtra(String k) { return (String)x.get(k); }
    public int getIntExtra(String k,int d) { return (Integer)x.getOrDefault(k,d); }
    public android.net.Uri getData() { return data; }
    public ClipData getClipData() { return null; }
}
