package app.arcus.transfer;

import android.content.Context;
import android.net.Uri;
import org.json.*;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.*;

/** Runs the real Link and Clipboard over loopback with small stand-ins for Android's classes. */
public class LinkTest {
    static int checks,failures;
    static void check(boolean ok,String what) {
        checks++;
        System.out.println((ok?"ok   ":"FAIL ")+what);
        if(!ok)failures++;
    }
    static boolean until(BooleanSupplier b,int ms)throws Exception {
        long e=System.currentTimeMillis()+ms;
        while(System.currentTimeMillis()<e) {
            if(b.getAsBoolean())return true;
            Thread.sleep(20);
        }
        return b.getAsBoolean();
    }
    static Link device()throws Exception {
        Context c=new Context(Files.createTempDirectory("arcus").toFile());
        Link l=new Link(c);
        l.prefs.edit().putString("lang","en");
        l.ui=new Home();
        l.start();
        return l;
    }
    static Link.Peer peer(Link l)throws Exception { return new Link.Peer("127.0.0.1",l.identity()); }
    static Socket raw(Link l,String route,String body)throws Exception {
        Socket s=new Socket("127.0.0.1",l.httpPort);
        byte[] b=body.getBytes(StandardCharsets.UTF_8);
        s.getOutputStream().write(("POST /api/localsend/v2/"+route+" HTTP/1.1\r\nContent-Length: "+b.length+"\r\n\r\n").getBytes());
        s.getOutputStream().write(b);
        s.getOutputStream().flush();
        s.setSoTimeout(70000);
        return s;
    }
    static int code(Socket s)throws Exception {
        String line=new BufferedReader(new InputStreamReader(s.getInputStream())).readLine();
        return line==null?-1:Integer.parseInt(line.split(" ")[1]);
    }
    static String offer(int n,long size)throws Exception {
        JSONObject f=new JSONObject();
        for(int i=0;i<n;i++)f.put("f"+i,new JSONObject().put("id","f"+i).put("fileName","a"+i+".txt").put("size",size));
        return new JSONObject().put("info",new JSONObject().put("alias","PC").put("fingerprint","pc").put("arcusChat",true)).put("files",f).toString();
    }
    static Object call(Object o,String m,Object... a)throws Exception {
        for(var x:o.getClass().getDeclaredMethods())if(x.getName().equals(m)&&x.getParameterCount()==a.length) {
            x.setAccessible(true);
            return x.invoke(o,a);
        }
        throw new NoSuchMethodException(m);
    }
    public static void main(String[] args)throws Exception {
        Link a=device(),b=device();
        Random r=new Random(1);
        // --- send and receive: several files, 0 bytes, several chunks, same name, Chinese and odd names
        b.prefs.edit().putBoolean("auto",false);
        byte[] big=new byte[9_000_001];
        r.nextBytes(big);
        List<Uri> uris=new ArrayList<>();
        uris.add(a.context.resolver.add("content://t/1","照片 1.jpg",(long)big.length,big));
        uris.add(a.context.resolver.add("content://t/2","empty.txt",0L,new byte[0]));
        uris.add(a.context.resolver.add("content://t/3","照片 1.jpg",3L,new byte[]{1,2,3}));
        uris.add(a.context.resolver.add("content://t/4","100% & más+.txt",2L,new byte[]{4,5}));
        check(a.send(peer(b),uris,false),"send starts");
        Link.Offer o=b.ui.asked.poll(5,TimeUnit.SECONDS);
        check(o!=null,"receiver asks");
        check(!a.send(peer(b),uris,false),"second send refused while busy");
        b.answer(o,true);
        b.answer(o,false); // the screen locks: the closed question is cancelled, which must change nothing
        check(o.approved,"locking the screen after accepting does not refuse the transfer");
        check(until(()->!a.sending,20000)&&a.status.startsWith("Sent to"),"sent: "+a.status);
        check(Arrays.equals(Files.readAllBytes(new File(b.inbox,"照片 1.jpg").toPath()),big),"big file intact");
        check(new File(b.inbox,"empty.txt").length()==0&&new File(b.inbox,"empty.txt").exists(),"0-byte file");
        check(new File(b.inbox,"照片 1 (1).jpg").length()==3,"same name kept apart");
        check(new File(b.inbox,"100% & más+.txt").length()==2,"odd name");
        // --- rejected
        a.send(peer(b),uris,false);
        b.answer(b.ui.asked.poll(5,TimeUnit.SECONDS),false);
        until(()->!a.sending,5000);
        check(a.status.contains("declined"),"reject: "+a.status);
        // --- sender gives up while the receiver decides (LocalSend closes the connection)
        Socket s=raw(b,"prepare-upload",offer(1,3));
        o=b.ui.asked.poll(5,TimeUnit.SECONDS);
        s.close();
        check(until(()->b.ui.withdrawn==1,3000),"question withdrawn when the sender leaves");
        Socket s2=raw(b,"prepare-upload",offer(1,3));
        Link.Offer o2=b.ui.asked.poll(3,TimeUnit.SECONDS);
        check(o2!=null,"next sender is not told 'busy' after that");
        if(o2!=null) {
            b.answer(o2,true);
            check(code(s2)==200,"accept still works");
            // --- the sender disappears in the middle of a file
            Socket up=new Socket("127.0.0.1",b.httpPort);
            up.getOutputStream().write(("POST /api/localsend/v2/upload?sessionId="+o2.session+"&fileId=f0&token="+o2.tokens.getString("f0")+" HTTP/1.1\r\nContent-Length: 3\r\n\r\nx").getBytes());
            up.getOutputStream().flush();
            Thread.sleep(200);
            up.close();
            check(until(()->b.ui.told.stream().anyMatch(t->t.contains("interrupted")),3000),"receiver told about the interrupted transfer: "+b.ui.told);
        }
        // --- sender cancels an accepted transfer
        Socket s3=raw(b,"prepare-upload",offer(1,3));
        Link.Offer o3=b.ui.asked.poll(5,TimeUnit.SECONDS);
        if(o3!=null) {
            b.answer(o3,true);
            code(s3);
            check(code(raw(b,"cancel?sessionId="+o3.session,""))==200,"cancel");
            check(until(()->b.ui.told.stream().anyMatch(t->t.contains("cancelled")),2000),"receiver told about the cancel");
        }
        // --- unreadable, unknown size, unusable name
        Uri gone=a.context.resolver.add("content://t/5","x.txt",5L,new byte[5]);
        a.context.resolver.files.get("content://t/5").gone=true;
        b.prefs.edit().putBoolean("auto",true);
        a.ui.told.clear();
        a.send(peer(b),List.of(gone),false);
        until(()->!a.sending,5000);
        check(a.status.equals("Send failed: the file can't be read"),"unreadable file: "+a.status);
        check(until(()->a.ui.told.size()==1,1000),"failure is told, not only written on the device list");
        Uri nosize=a.context.resolver.add("content://t/6","cloud.txt",null,new byte[]{1,2,3,4});
        a.send(peer(b),List.of(nosize),false);
        until(()->!a.sending,5000);
        check(a.status.startsWith("Sent"),"size asked from the file itself: "+a.status);
        Uri none=a.context.resolver.add("content://t/7","cloud.txt",null,new byte[]{1,2,3});
        a.send(peer(b),List.of(none),false);
        until(()->!a.sending,5000);
        check(a.status.contains("does not say its size"),"no size at all: "+a.status);
        Uri longName=a.context.resolver.add("content://t/8","长".repeat(80)+".txt",2L,new byte[]{1,2});
        a.send(peer(b),List.of(longName),false);
        until(()->!a.sending,5000);
        check(a.status.startsWith("Sent"),"too long name: "+a.status);
        Uri shrunk=a.context.resolver.add("content://t/9","s.txt",9L,new byte[]{1,2});
        a.send(peer(b),List.of(shrunk),false);
        until(()->!a.sending,5000);
        check(a.status.equals("Send failed: the file can't be read"),"file shorter than announced: "+a.status);
        until(()-> {
            Thread.yield();
            return a.send(peer0(b),List.of(nosize),false);
        },100);
        until(()->!a.sending,5000);
        check(a.context.grants.stream().filter(g->g.startsWith("+")).count()==a.context.grants.stream().filter(g->g.startsWith("-")).count()&&!a.context.grants.isEmpty(),"read permission kept during the transfer and given back: "+a.context.grants.size());
        // --- a LocalSend receiver that accepts only some files, and one that vanishes
        List<String> got=Collections.synchronizedList(new ArrayList<>());
        ServerSocket part=server((line,body)-> {
            if(line.contains("prepare-upload")) {
                JSONObject f=new JSONObject(body).getJSONObject("files");
                String k=null;
                for(Iterator<String> i=f.keys();i.hasNext();) {
                    String x=i.next();
                    if(f.getJSONObject(x).getString("fileName").equals("empty.txt"))k=x;
                }
                return "{\"sessionId\":\"s\",\"files\":{\""+k+"\":\"tok\"}}";
            }
            got.add(line);
            return "";
        });
        Link.Peer ls=new Link.Peer("127.0.0.1",new JSONObject().put("alias","LS").put("port",part.getLocalPort()).put("fingerprint","ls"));
        a.send(ls,uris,false);
        until(()->!a.sending,8000);
        check(a.status.equals("LS took 1 of 4 files")&&got.stream().filter(l->l.contains("/upload")).count()==1,"partial acceptance: "+a.status+" "+got.size());
        ServerSocket drop=new ServerSocket(0,50,InetAddress.getByName("127.0.0.1"));
        new Thread(()-> {
            while(true)try {
                Socket x=drop.accept();
                x.getInputStream().read();
                x.close();
            } catch(IOException e) { return; }
        }).start();
        Link.Peer dp=new Link.Peer("127.0.0.1",new JSONObject().put("alias","D").put("port",drop.getLocalPort()).put("fingerprint","d"));
        a.send(dp,uris,false);
        until(()->!a.sending,8000);
        check(a.status.equals("Send failed: the connection was lost"),"peer drops the connection: "+a.status);
        Link.Peer off=new Link.Peer("127.0.0.1",new JSONObject().put("alias","O").put("port",9).put("fingerprint","o"));
        a.send(off,uris,false);
        until(()->!a.sending,8000);
        check(a.status.contains("can't be reached"),"peer off: "+a.status);
        // --- conversation: attachment arrives without a question; sent file without a local copy still shows
        b.prefs.edit().putBoolean("auto",false);
        a.send(peer(b),List.of(nosize),true);
        until(()->!a.sending,5000);
        check(b.chats.all.stream().anyMatch(m->!m.out&&m.body.equals("cloud.txt"))&&a.chats.all.stream().anyMatch(m->m.out&&m.file!=null),"conversation attachment on both sides");
        a.chats.full=true;
        int before=a.chats.all.size();
        a.send(peer(b),List.of(nosize),true);
        until(()->!a.sending,5000);
        check(a.chats.all.size()==before+1,"sent attachment stays in the conversation without space for a copy");
        a.chats.full=false;
        // --- chat: lost answer, sent again → one message
        b.peers.put(a.fingerprint,peer(a));
        Set<String> ids=ConcurrentHashMap.newKeySet();
        int[] n={0};
        ServerSocket flaky=server((line,body)-> {
            if(line.contains("register"))return new JSONObject().put("fingerprint","fl").put("arcusChat",true).toString();
            ids.add(new JSONObject(body).getString("id"));
            if(n[0]++==0)throw new IOException("lost");
            return "";
        });
        Link.Peer fl=new Link.Peer("127.0.0.1",new JSONObject().put("alias","F").put("port",flaky.getLocalPort()).put("fingerprint","fl").put("arcusChat",true));
        check(!a.sendChat(fl,"hello"),"lost answer reported as failure");
        check(a.sendChat(fl,"hello")&&ids.size()==1,"sent again with the same id: "+ids.size());
        a.sendChat(fl,"hello");
        check(ids.size()==2,"the same words later are a new message");
        check(a.sendChat(peer(b),"你好 👋")&&b.chats.all.stream().anyMatch(m->m.body.equals("你好 👋")),"chat both ways");
        // --- many computers whose firewall swallows the answer must not stop the jobs threads
        ServerSocket mute=new ServerSocket(0,50,InetAddress.getByName("127.0.0.1"));
        DatagramSocket ds=new DatagramSocket();
        for(int i=0;i<12;i++) {
            byte[] j=new JSONObject().put("alias","W"+i).put("version","2.0").put("arcusChat",true).put("fingerprint","w"+i).put("protocol","http").put("port",mute.getLocalPort()).put("announce",true).toString().getBytes();
            ds.send(new DatagramPacket(j,j.length,InetAddress.getByName("127.0.0.1"),Link.PORT));
        }
        check(until(()->a.peers.size()+b.peers.size()>=10,3000),"announcements heard "+a.peers.size()+"/"+b.peers.size());
        Thread.sleep(300);
        CountDownLatch ran=new CountDownLatch(2);
        a.jobs.execute(ran::countDown);
        b.jobs.execute(ran::countDown);
        check(ran.await(2,TimeUnit.SECONDS),"jobs still run with 12 unreachable computers announcing");
        // --- clipboard copied before the connection exists
        a.ui.clip.clear();
        a.prefs.edit().putBoolean("clipboard",true);
        a.peers.put("0",new Link.Peer("127.0.0.1",new JSONObject().put("alias","Mac").put("fingerprint","0")));
        a.clipboard.update();
        a.clipboard.send("copied before",System.currentTimeMillis());
        Thread.sleep(300);
        Socket mac=new Socket("127.0.0.1",45318);
        mac.setSoTimeout(3000);
        DataOutputStream mo=new DataOutputStream(mac.getOutputStream());
        DataInputStream mi=new DataInputStream(mac.getInputStream());
        byte[] hi=new JSONObject().put("type","hello").put("fingerprint","0").toString().getBytes();
        mo.writeInt(hi.length);
        mo.write(hi);
        mo.flush();
        check(new String(Link.read(mi,mi.readInt())).contains("hello"),"clipboard hello");
        String late="";
        try {
            late=new JSONObject(new String(Link.read(mi,mi.readInt()),StandardCharsets.UTF_8)).optString("content");
        } catch(IOException e) {}
        check(late.equals("copied before"),"text copied before the connection existed arrives: '"+late+"'");
        // X copied, then the Mac sends Y: X, still the text on this phone, must not go back over it
        long copied=System.currentTimeMillis();
        Thread.sleep(20);
        byte[] y=new JSONObject().put("type","clipboard").put("content","Y").put("hash",Link.id()).toString().getBytes();
        y=new JSONObject(new String(y)).put("hash",LinkTest.hash("Y")).toString().getBytes();
        mo.writeInt(y.length);
        mo.write(y);
        mo.flush();
        check("Y".equals(a.ui.clip.poll(3,TimeUnit.SECONDS)),"clipboard received");
        a.clipboard.send("X",copied);
        mac.setSoTimeout(700);
        String over="";
        try {
            over=new JSONObject(new String(Link.read(mi,mi.readInt()),StandardCharsets.UTF_8)).optString("content");
        } catch(IOException e) {}
        check(over.isEmpty(),"older text is not sent over the newer one: '"+over+"'");
        Thread.sleep(5);
        a.clipboard.send("Z",System.currentTimeMillis());
        mac.setSoTimeout(3000);
        try {
            over=new JSONObject(new String(Link.read(mi,mi.readInt()),StandardCharsets.UTF_8)).optString("content");
        } catch(IOException e) {}
        check(over.equals("Z"),"what is copied after it is: '"+over+"'");
        // --- save folder: overwriting a longer file, and the type a document is created with
        File tree=java.nio.file.Files.createTempDirectory("tree").toFile();
        a.prefs.edit().putString("tree",tree.getPath());
        File in=new File(a.inbox,"photo.jpg");
        Files.write(in.toPath(),new byte[]{1,2});
        Files.write(new File(tree,"photo.jpg").toPath(),new byte[50]);
        Storage.save(a.context,a.prefs,in);
        check(new File(tree,"photo.jpg").length()==2,"overwritten file is not left with the old end: "+new File(tree,"photo.jpg").length());
        check("image/jpeg".equals(android.provider.DocumentsContract.lastType),"document type keeps the extension apart: "+android.provider.DocumentsContract.lastType);
        System.exit(done());
    }
    static Link.Peer peer0(Link l) {
        try { return peer(l); } catch(Exception e) { throw new RuntimeException(e); }
    }
    static String hash(String c)throws Exception {
        byte[] d=java.security.MessageDigest.getInstance("SHA-256").digest(c.getBytes("UTF-8"));
        String h="";
        for(int i=0;i<8;i++)h+=String.format("%02x",d[i]&255);
        return h;
    }
    static int done() {
        System.out.println(checks+" checks, "+failures+" failures");
        return failures>0?1:0;
    }
    interface H { String on(String line,String body)throws Exception; }
    static ServerSocket server(H h)throws Exception {
        ServerSocket ss=new ServerSocket(0,50,InetAddress.getByName("127.0.0.1"));
        new Thread(()-> {
            while(true)try {
                Socket s=ss.accept();
                new Thread(()-> {
                    try(s) {
                        InputStream in=s.getInputStream();
                        String head=Link.headers(in);
                        int len=0;
                        for(String l:head.split("\r\n"))if(l.toLowerCase().startsWith("content-length:"))len=Integer.parseInt(l.substring(15).trim());
                        String body=new String(Link.read(in,len),StandardCharsets.UTF_8);
                        String out=h.on(head.split("\r\n")[0],body);
                        Link.reply(s.getOutputStream(),200,out);
                    } catch(Exception e) {}
                }).start();
            } catch(IOException e) { return; }
        }).start();
        return ss;
    }
}
