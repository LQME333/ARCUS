package app.arcus.transfer;

import android.app.*;
import android.content.*;
import android.net.Uri;
import android.os.*;
import java.io.*;
import java.lang.reflect.*;
import java.net.*;
import java.nio.file.Files;
import java.util.*;
import org.json.*;

/** The real compiled Home, WebDevices, Reception, Transfer and Link, over an android.jar that does nothing. */
public class RealTest {
    static int checks,failures;
    static void check(boolean ok,String w) {
        checks++;
        System.out.println((ok?"ok   ":"FAIL ")+w);
        if(!ok)failures++;
    }
    static File dir;
    static final Map<String,Object> pr=new java.util.concurrent.ConcurrentHashMap<>();
    static final List<Class<?>> started=new ArrayList<>();
    static final List<String> stoppedServices=new ArrayList<>();
    static SharedPreferences prefs() {
        Object[] ed=new Object[1];
        ed[0]=java.lang.reflect.Proxy.newProxyInstance(RealTest.class.getClassLoader(),new Class[]{SharedPreferences.Editor.class},(p,m,a)-> {
            if(m.getName().startsWith("put"))pr.put((String)a[0],a[1]);
            if(m.getName().equals("remove"))pr.remove(a[0]);
            return m.getReturnType()==void.class?null:m.getReturnType()==boolean.class?true:p;
        });
        return (SharedPreferences)java.lang.reflect.Proxy.newProxyInstance(RealTest.class.getClassLoader(),new Class[]{SharedPreferences.class},(p,m,a)->m.getName().equals("edit")?ed[0]:m.getName().startsWith("get")?pr.getOrDefault(a[0],a[1]):null);
    }
    static class Ctx extends ContextWrapper {
        Ctx() { super(null); }
        public Context getApplicationContext() { return this; }
        public SharedPreferences getSharedPreferences(String n,int m) { return RealTest.prefs(); }
        public File sub(String s) {
            File f=new File(dir,s);
            f.mkdirs();
            return f;
        }
        public File getFilesDir() { return sub("files"); }
        public File getCacheDir() { return sub("cache"); }
        public File getNoBackupFilesDir() { return sub("nb"); }
        public android.database.sqlite.SQLiteDatabase openOrCreateDatabase(String n,int m,android.database.sqlite.SQLiteDatabase.CursorFactory f) { return new android.database.sqlite.SQLiteDatabase(); }
        public android.content.res.Resources getResources() {
            return new android.content.res.Resources(null,null,null) {
                public android.content.res.Configuration getConfiguration() { return new android.content.res.Configuration(); }
            };
        }
        public ContentResolver getContentResolver() {
            return new ContentResolver(this) {
                public OutputStream openOutputStream(Uri u,String m)throws FileNotFoundException { return new FileOutputStream(u.toString()); }
            };
        }
        public Object getSystemService(String s) { return clip; }
        public ComponentName startForegroundService(Intent i) {
            started.add(i.c);
            return null;
        }
        public boolean stopService(Intent i) {
            stoppedServices.add(i.c.getSimpleName());
            return true;
        }
        public String getPackageName() { return "app.arcus.transfer"; }
    }
    // --- the web service, inside this process
    interface Web { Object[] answer(String op,JSONObject body); }
    static volatile Web web;
    static class Fake extends HttpURLConnection {
        ByteArrayOutputStream b=new ByteArrayOutputStream();
        Object[] r;
        Fake(URL u) { super(u); }
        public void connect() {}
        public void disconnect() {}
        public boolean usingProxy() { return false; }
        public OutputStream getOutputStream() { return b; }
        public int getResponseCode()throws IOException {
            if(r==null)r=web.answer(url.getPath().replaceFirst(".*/",""),new JSONObject(b.toString("UTF-8")));
            return (Integer)r[0];
        }
        public int getContentLength() { return -1; }
        public InputStream getInputStream() { return new ByteArrayInputStream(((String)r[1]).getBytes()); }
        public InputStream getErrorStream() { return getInputStream(); }
    }
    static Object get(Object o,String f)throws Exception {
        Field x=o.getClass().getDeclaredField(f);
        x.setAccessible(true);
        return x.get(o);
    }
    static void set(Object o,Class<?> c,String f,Object v)throws Exception {
        Field x=c.getDeclaredField(f);
        x.setAccessible(true);
        x.set(o,v);
    }
    static boolean until(java.util.function.BooleanSupplier b)throws Exception {
        for(int i=0;i<300;i++) {
            Handler.run(0);
            if(b.getAsBoolean())return true;
            Thread.sleep(10);
        }
        return false;
    }
    static Object call(Object o,String n,Object... a)throws Exception {
        for(Method m:o.getClass().getDeclaredMethods())if(m.getName().equals(n)&&m.getParameterCount()==a.length) {
            m.setAccessible(true);
            return m.invoke(o,a);
        }
        throw new NoSuchMethodException(n);
    }
    static android.text.Editable editable(String text) {
        return (android.text.Editable)java.lang.reflect.Proxy.newProxyInstance(RealTest.class.getClassLoader(),new Class[]{android.text.Editable.class},(p,m,a)->m.getName().equals("toString")?text:m.getName().equals("length")?(Object)text.length():null);
    }
    static class Result extends Intent { Result(File f){data=Uri.parse(f.getPath());} }
    static Object clip;
    public static void main(String[] z) {
        try { all(); } catch(Throwable t) {
            t.printStackTrace(System.out);
            System.exit(2);
        }
    }
    static void all()throws Exception {
        dir=Files.createTempDirectory("arcus").toFile();
        URL.setURLStreamHandlerFactory(p->p.equals("https")?new URLStreamHandler() { protected URLConnection openConnection(URL u){return new Fake(u);} }:null);
        pr.put("lang","en");
        pr.put("webSecret","secret");
        Ctx c=new Ctx();
        Link l=new Link(c);
        l.timer.shutdownNow();
        set(null,Link.class,"instance",l);
        // 3. the same words again, after the first ones arrived without an answer
        List<String> ids=new ArrayList<>();
        List<JSONObject> stored=new ArrayList<>();
        boolean[] lost={true};
        long[] seq={0};
        Web service=(op,b)-> {
            if(op.equals("send")) {
                String id=b.getString("id");
                ids.add(id);
                if(stored.stream().noneMatch(m->m.getString("id").equals(id)))stored.add(new JSONObject().put("seq",++seq[0]).put("id",id).put("sender",l.fingerprint).put("recipient",b.getString("to")).put("body",b.getString("body")).put("date",1).put("file",JSONObject.NULL).put("size",0));
                return lost[0]?new Object[]{504,"gateway"}:new Object[]{200,"{\"ok\":true}"};
            }
            if(op.equals("state")) {
                JSONArray m=new JSONArray();
                for(JSONObject x:stored)if(x.getLong("seq")>b.getLong("after"))m.put(x);
                return new Object[]{200,new JSONObject().put("peers",new JSONArray()).put("messages",m).toString()};
            }
            return new Object[]{404,"{\"error\":\"x\"}"};
        };
        web=service;
        l.web.sendText("web-1","ok");
        until(()->ids.size()==1&&!l.web.working());
        l.web.sendText("web-1","ok");
        until(()->ids.size()==2&&!l.web.working());
        check(ids.get(0).equals(ids.get(1))&&stored.size()==1,"sent again at once: one message");
        call(l.web,"poll");
        lost[0]=false;
        l.web.sendText("web-1","ok");
        until(()->ids.size()==3&&!l.web.working());
        check(stored.size()==2,"after a sync showed it, the same words are a new message: "+stored.size());
        lost[0]=true;
        l.web.sendText("web-1","hey");
        until(()->ids.size()==4&&!l.web.working());
        Handler.now+=5*60000+1;
        lost[0]=false;
        l.web.sendText("web-1","hey");
        until(()->ids.size()==5&&!l.web.working());
        check(!ids.get(3).equals(ids.get(4)),"and five minutes later");
        // 5. 401
        for(String[] t:new String[][]{{"<html>Sign in</html>","keeps"},{"{\"message\":\"login\"}","keeps"},{"","keeps"},{"{\"error\":\"unpaired\"}","drops"}}) {
            pr.put("webSecret","secret");
            web=(op,b)->new Object[]{401,t[0]};
            String said="";
            try { call(l.web,"poll"); } catch(InvocationTargetException e) { said=e.getCause().getMessage(); }
            check(pr.containsKey("webSecret")==t[1].equals("keeps"),"401 "+t[0]+" "+t[1]+" the registration");
            check(said.contains("no longer registered")==t[1].equals("drops")&&(t[1].equals("drops")||said.contains("not available")),"and says so: "+said);
        }
        pr.put("webSecret","secret");
        // 1. attachments saved close together: A's picker is open when B and C finish downloading behind it
        Activity.on=c;
        Home h=new Home();
        h.link=l;
        h.web=l.web;
        l.web.home=h;
        l.ui=h;
        // 6. the text went back to its field because the answer was lost; once a sync shows it, it leaves the field
        web=service;
        String[] typed={""};
        h.draftView=new android.widget.EditText(null) {
            public android.text.Editable getText() { return editable(typed[0]); }
            public void setText(CharSequence t) { typed[0]=t.toString(); }
        };
        h.draftPeer="web-1";
        for(String later:new String[]{"","changed since"}) {
            typed[0]="";
            h.drafts.clear();
            lost[0]=true;
            int before=ids.size();
            l.web.sendText("web-1","see you");
            until(()->ids.size()>before&&!l.web.working()&&typed[0].equals("see you"));
            check(typed[0].equals("see you"),"not confirmed: back in its field");
            if(!later.isEmpty())typed[0]=later;
            call(l.web,"poll");
            Handler.run(0);
            check(typed[0].equals(later),"it had arrived: the field has '"+typed[0]+"'");
        }
        // the same with another conversation open
        h.drafts.clear();
        h.draftPeer="web-2";
        typed[0]="for somebody else";
        int before=ids.size();
        l.web.sendText("web-1","see you");
        until(()->ids.size()>before&&!l.web.working()&&h.drafts.containsKey("web-1"));
        call(l.web,"poll");
        Handler.run(0);
        check(!h.drafts.containsKey("web-1")&&typed[0].equals("for somebody else"),"the kept draft goes too, other conversations stay: "+h.drafts);
        lost[0]=false;
        h.draftView=null;
        h.drafts.clear();
        web=(op,b)->new Object[]{200,"{\"data\":\""+Base64.getEncoder().encodeToString(("bytes of "+b.getLong("seq")).getBytes())+"\"}"};
        String[] names={"A.txt","B.txt","C.txt","D.txt"};
        File[] to=new File[4];
        for(int i=0;i<4;i++)to[i]=new File(dir,"chosen-"+names[i]);
        l.web.save("1","A.txt");
        until(()->h.launched.size()==1);
        l.ui=null; // the picker covers Arcus
        l.web.save("2","B.txt");
        l.web.save("3","C.txt");
        l.web.save("4","D.txt");
        until(()->!l.web.working());
        Handler.run(0);
        List<String> out=new ArrayList<>();
        int at=0;
        for(int turn=0;turn<6&&at<h.launched.size();turn++) {
            l.ui=h;
            l.web.offerSaved(); // onStart comes before the result
            Intent i=h.launched.get(at++);
            String title=i.getStringExtra("android.intent.extra.TITLE");
            int n=title.charAt(0)-'A';
            boolean cancel=title.equals("B.txt");
            h.onActivityResult(3,cancel?0:-1,cancel?null:new Result(to[n]));
            Thread.sleep(150);
            Handler.run(0);
        }
        for(int i=0;i<4;i++)out.add(names[i]+"="+(to[i].exists()?Files.readString(to[i].toPath()):"-"));
        check(out.toString().equals("[A.txt=bytes of 1, B.txt=-, C.txt=bytes of 3, D.txt=bytes of 4]"),"each attachment in the document chosen for it (B cancelled): "+out);
        check(h.launched.size()==4&&h.exporting==null,"asked once for each: "+h.launched.size());
        // 2. background reception ends in the middle of a transfer
        pr.put("auto",true);
        l.ui=null;
        l.web.home=null;
        for(boolean tick:new boolean[]{false,true}) {
            started.clear();
            stoppedServices.clear();
            Reception r=new Reception();
            r.on=c;
            l.background=true;
            set(r,Reception.class,"deadline",SystemClock.elapsedRealtime()+900000);
            l.sending=true;
            Handler.run(0);
            if(tick) {
                Handler.now+=900001;
                try { call(l,"tick"); } catch(InvocationTargetException e) {}
                check(stoppedServices.isEmpty(),"tick at the deadline lets the transfer go on: "+stoppedServices);
                l.sending=false;
                try { call(l,"tick"); } catch(InvocationTargetException e) {}
                check(stoppedServices.contains("Reception"),"and ends it afterwards");
            }
            else {
                ((Runnable)get(r,"finish")).run();
                Handler.run(5000);
                check(!r.stopped,"the service's own timer lets the transfer go on");
                l.sending=false;
                Handler.run(1500);
                check(r.stopped,"and ends it afterwards");
            }
            l.sending=true;
            l.background=true;
            started.clear();
            r.onDestroy();
            check(started.contains(Transfer.class),"ended by the user in the middle: handed to the transfer service");
            l.sending=false;
            Handler.run(0);
        }
        // 4. clipboard: X copied, Y received while Arcus had no focus, then Arcus comes to the front
        l.ui=h;
        pr.put("clipboard",true);
        long[] when={System.currentTimeMillis()-5000};
        String[] text={"X"};
        clip=new ClipboardManager() {
            public ClipData getPrimaryClip() {
                return new ClipData(null,null,null) {
                    public int getItemCount() { return 1; }
                    public Item getItemAt(int i) {
                        return new Item("") { public CharSequence getText(){return text[0];} };
                    }
                    public ClipDescription getDescription() {
                        return new ClipDescription(null,null) { public long getTimestamp(){return when[0];} };
                    }
                };
            }
        };
        h.sendClipboard();
        Thread.sleep(100);
        check("X".equals(get(l.clipboard,"waiting")),"copied a moment ago: goes to whoever connects");
        try { set(l.clipboard,Clipboard.class,"received",System.currentTimeMillis()); } catch(NoSuchFieldException old) {}
        set(l.clipboard,Clipboard.class,"waiting",null);
        h.lastClipboard=null;
        h.sendClipboard();
        Thread.sleep(100);
        check(get(l.clipboard,"waiting")==null,"a newer text came from a device: X is not sent");
        Thread.sleep(5);
        when[0]=System.currentTimeMillis();
        h.sendClipboard();
        Thread.sleep(100);
        check("X".equals(get(l.clipboard,"waiting")),"X copied again later is sent");
        // the clock was set back after a device sent its text
        set(l.clipboard,Clipboard.class,"received",System.currentTimeMillis()+3600000);
        set(l.clipboard,Clipboard.class,"waiting",null);
        h.lastClipboard=null;
        when[0]=System.currentTimeMillis();
        h.sendClipboard();
        Thread.sleep(100);
        check("X".equals(get(l.clipboard,"waiting"))&&(Long)get(l.clipboard,"received")==0,"after the clock is set back, new copies are still sent");
        System.out.println(checks+" checks, "+failures+" failures");
        System.exit(failures);
    }
}
