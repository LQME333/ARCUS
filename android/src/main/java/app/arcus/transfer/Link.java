package app.arcus.transfer;

import android.content.*;
import android.database.Cursor;
import android.net.Uri;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.SystemClock;
import android.provider.OpenableColumns;
import org.json.*;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;

final class Link {
    static final int PORT = 53317;
    static final int CHUNK = 4 * 1024 * 1024;
    static final String ROOT = "/api/localsend/v2/";
    @android.annotation.SuppressLint("StaticFieldLeak") // Link owns the application context.
    private static Link instance;
    static synchronized Link get(Context c) {
        if (instance == null) instance = new Link(c.getApplicationContext());
        return instance;
    }
    final Context context;
    final SharedPreferences prefs;
    final File inbox;
    final Map<String,Peer> peers = new ConcurrentHashMap<>();
    final ExecutorService jobs = Executors.newFixedThreadPool(4);
    final ScheduledExecutorService timer = Executors.newSingleThreadScheduledExecutor();
    final ThreadPoolExecutor workers = new ThreadPoolExecutor(0,8,30,TimeUnit.SECONDS,new SynchronousQueue<>());
    volatile Home ui;
    volatile boolean background, sending;
    volatile String status="";
    volatile ServerSocket server;
    volatile MulticastSocket udp;
    private WifiManager.MulticastLock lock;
    private Offer offer;
    final Set<File> autoSaving = ConcurrentHashMap.newKeySet();
    private final LinkedHashMap<String, Offer> receipts = new LinkedHashMap<>();
    final String fingerprint;
    final Clipboard clipboard;
    final Chats chats;
    final WebDevices web;
    /** Conversations with messages the user has not opened yet. */
    private final Set<String> unread = ConcurrentHashMap.newKeySet();
    boolean unread(String peer){return unread.contains(peer);}
    void markRead(String peer){if(unread.remove(peer))prefs.edit().putStringSet("unread",new HashSet<>(unread)).apply();}
    /** Marks a conversation unread unless it is open on screen right now. */
    void markUnread(String peer){
        Home h=ui;if(h!=null&&peer.equals(h.chatPeer))return;
        if(unread.add(peer))prefs.edit().putStringSet("unread",new HashSet<>(unread)).apply();
    }
    static String id(){ return UUID.randomUUID().toString(); }
    static class Peer {
        final String host,name,id; final int port,icon; final boolean chat; final long seen=SystemClock.elapsedRealtime();
        Peer(String h,JSONObject j){host=h; name=j.optString("alias");port=j.optInt("port",PORT);id=j.optString("fingerprint");chat=j.optBoolean("arcusChat");
            icon=iconFor(j.optString("arcusFormFactor",j.optString("deviceType")));}
        static String kind(JSONObject j){return j.optString("arcusFormFactor",j.optString("deviceType"));}
        /** Same device icons on every platform; also used for offline devices from their remembered kind. */
        static int iconFor(String kind){
            switch(kind){
                case "desktop":return R.drawable.arcus_desktop;
                case "laptop":return R.drawable.arcus_laptop;
                case "tablet":return R.drawable.arcus_tablet;
                case "widephone":return R.drawable.arcus_widephone;
                default:return R.drawable.arcus_phone;
            }}
    }
    static class Offer {
        final String session=id(),host,alias;
        final JSONObject files,tokens=new JSONObject();
        final CountDownLatch decision=new CountDownLatch(1);
        final boolean auto, chunked, conversation;
        final String peerId;
        final Map<String,Long> completed = new HashMap<>();
        String partialKey;
        File partial;
        long confirmed;
        boolean approved,busy;
        long last=SystemClock.elapsedRealtime();
        Offer(String h,JSONObject p,boolean a)throws Exception{
            JSONObject info=p.getJSONObject("info");
            host=h;alias=info.getString("alias");files=p.getJSONObject("files");chunked=p.optBoolean("arcusChunked");
            // Attachments sent from a conversation go straight into that conversation, without a prompt.
            conversation=p.optBoolean("arcusChat")&&info.optBoolean("arcusChat")&&!info.optString("fingerprint").isEmpty();
            peerId=info.optString("fingerprint");auto=a||conversation;
            if(files.length()<1||files.length()>30)throw new IOException("1–30 files");
            for(Iterator<String> i=files.keys();i.hasNext();){
                String key=i.next();JSONObject f=files.getJSONObject(key);
                if(!key.matches("[a-zA-Z0-9-]{1,128}")||!key.equals(f.optString("id"))||!validName(f.optString("fileName"))||f.getLong("size")<0)throw new IOException("Invalid file");
                tokens.put(key,id());
            }
        }
    }
    static boolean validName(String s){return !s.isEmpty()&&!s.equals(".")&&!s.equals("..")&&s.getBytes(StandardCharsets.UTF_8).length<=220&&s.chars().noneMatch(c->c<32||(c>=127&&c<=159)||c=='/'||c==92);}
    Link(Context c){
        context=c;prefs=c.getSharedPreferences("arcus",0);
        fingerprint=prefs.getString("fingerprint",id());prefs.edit().putString("fingerprint",fingerprint).apply();
        clipboard = new Clipboard(this);
        chats = new Chats(c);
        unread.addAll(prefs.getStringSet("unread",Collections.emptySet()));
        web = new WebDevices(this);
        inbox=new File(c.getFilesDir(),"received");inbox.mkdirs();
        File[] stale=c.getCacheDir().listFiles((d,n)->n.startsWith("arcus-part-"));if(stale!=null)for(File f:stale)f.delete();
        // Pasted files wait in the cache until they are sent, web attachments until they are saved; a day later
        // neither is needed any more.
        for(String folder:new String[]{"pasted","web"}){
            File[] old=new File(c.getCacheDir(),folder).listFiles(f->System.currentTimeMillis()-f.lastModified()>86400000L);
            if(old!=null)for(File f:old)Chats.delete(f);
        }
        timer.scheduleWithFixedDelay(()->{try{tick();}catch(Exception ignored){}},0,5,TimeUnit.SECONDS);
    }
    String tr(String en,String es,String zh){
        String l=prefs.getString("lang","");if(l.isEmpty())l=Locale.getDefault().getLanguage();
        return l.equals("zh")?zh:l.equals("es")?es:en;
    }
    JSONObject identity()throws Exception{return new JSONObject().put("alias",prefs.getString("alias",Build.MODEL)).put("version","2.0").put("deviceType","mobile").put("arcusFormFactor",context.getResources().getConfiguration().smallestScreenWidthDp>=600?"tablet":"phone").put("arcusChat",true).put("deviceModel",Build.MODEL).put("fingerprint",fingerprint).put("protocol","http").put("port",httpPort).put("download",false);}
    void changed(){Home h=ui;if(h!=null)h.refresh();}
    void report(String s){status=s;changed();}
    synchronized void start(){
        clipboard.update();
        long now=SystemClock.elapsedRealtime();if(peers.values().removeIf(p->now-p.seen>25000))changed();
        if(server!=null)return;
        try{
            ServerSocket ss=listen();server=ss;
            if(httpPort!=PORT)report(tr("Another app (for example LocalSend) uses port 53317, so Arcus switched to port "+httpPort+".",
                "Otra app (por ejemplo LocalSend) usa el puerto 53317; Arcus usa ahora el "+httpPort+".",
                "另一个应用（例如 LocalSend）占用了 53317 端口，Arcus 已改用 "+httpPort+" 端口。"));
            new Thread(()->accept(ss),"Arcus HTTP").start();
            WifiManager wifi=(WifiManager)context.getSystemService(Context.WIFI_SERVICE);
            lock=wifi.createMulticastLock("Arcus discovery");lock.acquire();
            openUdp();
            // Back from the background the list is empty: ask known devices directly too, so a lost multicast
            // packet does not leave them offline until the next probe.
            lastProbe=0;
            timer.execute(()->{try{announce(true);}catch(Exception ignored){}synchronized(this){probeKnown();}});
        }catch(Exception e){stop();report(tr("Arcus can't receive on this network right now: ","Arcus no puede recibir en esta red ahora: ","Arcus 暂时无法在当前网络接收：")+(e.getMessage()!=null?e.getMessage():e.getClass().getSimpleName()));}
    }
    /** Discovery socket on 53317, shared with other apps there (LocalSend sets address reuse too).
     *  Without it Arcus still receives and sends files and finds peers that announce themselves; tick() retries. */
    private synchronized void openUdp(){
        if(udp!=null||server==null)return;
        try{
            MulticastSocket ms=new MulticastSocket(null);ms.setReuseAddress(true);ms.bind(new InetSocketAddress(PORT));ms.setTimeToLive(1);
            udp=ms;synchronized(joined){joined.clear();}joinGroups(ms);
            new Thread(()->discover(ms),"Arcus discovery").start();
        }catch(IOException e){udp=null;}
    }
    private final Set<String> joined=new HashSet<>();
    /** Network cards on the local network: up, multicast-capable, with a private IPv4 (VPNs and mobile data excluded). */
    static List<NetworkInterface> cards(){
        List<NetworkInterface> out=new ArrayList<>();
        try{for(NetworkInterface n:Collections.list(NetworkInterface.getNetworkInterfaces())){
            if(!n.isUp()||n.isLoopback()||!n.supportsMulticast())continue;
            for(InetAddress a:Collections.list(n.getInetAddresses()))if(a instanceof Inet4Address&&(a.isSiteLocalAddress()||a.isLinkLocalAddress())){out.add(n);break;}
        }}catch(Exception ignored){}
        return out;
    }
    /** Joins the group on every card, so a VPN holding the default route does not hide the Wi-Fi. */
    private void joinGroups(MulticastSocket ms){
        InetSocketAddress group=new InetSocketAddress("224.0.0.167",PORT);Set<String> now=new HashSet<>();
        synchronized(joined){
            for(NetworkInterface n:cards()){
                now.add(n.getName());if(joined.contains(n.getName()))continue;
                try{ms.joinGroup(group,n);joined.add(n.getName());}catch(IOException ignored){}
            }
            joined.retainAll(now);
            if(joined.isEmpty())try{ms.joinGroup(InetAddress.getByName("224.0.0.167"));joined.add("");}catch(IOException ignored){}
        }
    }
    /** HTTP port in use; peers connect to the port we announce, so it may move off 53317. */
    volatile int httpPort=PORT;
    /** Binds 53317, or 53319… when another app (often LocalSend) already holds it. */
    private ServerSocket listen()throws IOException{
        IOException last=null;
        for(int port=PORT;port<=53339;port=port==PORT?53319:port+1){
            ServerSocket ss=new ServerSocket();
            try{ss.setReuseAddress(true);ss.bind(new InetSocketAddress(port));httpPort=port;return ss;}
            catch(IOException e){last=e;try{ss.close();}catch(IOException ignored){}}
        }
        throw last;
    }
    synchronized void idle(){if(ui==null)clipboard.stop();if(ui==null&&!background&&!sending&&offer==null)stop();}
    private synchronized void stop(){
        if(server!=null){try{server.close();}catch(Exception ignored){}server=null;}
        // Peers stay listed: back within 25 s (say, after viewing a photo) they are not shown offline for a
        // moment; tick() and start() drop the ones not heard from since.
        if(udp!=null){udp.close();udp=null;}if(lock!=null&&lock.isHeld())lock.release();
    }
    private void accept(ServerSocket ss){
        while(!ss.isClosed())try{
            Socket s=ss.accept();
            if(!local(s.getInetAddress())){s.close();continue;}
            try{workers.execute(()->handle(s));}catch(RejectedExecutionException e){s.close();}
        }catch(IOException ignored){}
    }
    static boolean local(InetAddress a){
        if(a.isSiteLocalAddress()||a.isLinkLocalAddress()||a.isLoopbackAddress())return true;
        try{for(NetworkInterface n:Collections.list(NetworkInterface.getNetworkInterfaces())) for(InterfaceAddress i:n.getInterfaceAddresses()){
            byte[] x=a.getAddress(),y=i.getAddress().getAddress();int bits=i.getNetworkPrefixLength();
            if(x.length!=4||y.length!=4||bits<=0)continue;
            boolean same=true;for(int b=0;b<bits;b++)if(((x[b/8]^y[b/8])&(128>>(b%8)))!=0){same=false;break;}
            if(same)return true;
        }}catch(Exception ignored){}return false;
    }
    void remember(InetAddress address,JSONObject j){
        String f=j.optString("fingerprint");int port=j.optInt("port");
        if(!local(address)||f.isEmpty()||f.equals(fingerprint)||!j.optString("protocol").equals("http")||!j.optString("version").equals("2.0")||port<1||port>65535)return;
        String kind=Peer.kind(j);if(!kind.equals(prefs.getString("kind:"+f,"")))prefs.edit().putString("kind:"+f,kind).apply(); // icon while offline
        String where=address.getHostAddress()+":"+port;if(!where.equals(prefs.getString("addr:"+f,"")))prefs.edit().putString("addr:"+f,where).apply(); // reached directly when multicast is lost
        Peer old=peers.put(f,new Peer(address.getHostAddress(),j));if(old==null||!old.name.equals(j.optString("alias")))changed();
    }
    /** Multicast often gets lost on Wi-Fi (power saving, routers that filter it), so the other device looks offline
     *  although it is on. Like LocalSend, also ask known devices directly over HTTP at their last address and,
     *  when that fails, every address of the local /24 network on the standard port. */
    private final ExecutorService probes=Executors.newFixedThreadPool(24,r->{Thread t=new Thread(r,"Arcus probe");t.setDaemon(true);return t;});
    private long lastProbe,lastScan;
    private void probeKnown(){
        long now=SystemClock.elapsedRealtime();if(now-lastProbe<9000||server==null)return;lastProbe=now;
        boolean missing=false;
        for(String f:chats.contacts().keySet()){
            if(f.startsWith("web-"))continue;
            Peer p=peers.get(f);if(p!=null&&now-p.seen<9000)continue;
            String where=prefs.getString("addr:"+f,"");int colon=where.lastIndexOf(':');
            if(colon<1){missing|=p==null;continue;}
            String host=where.substring(0,colon);int port;try{port=Integer.parseInt(where.substring(colon+1));}catch(NumberFormatException e){continue;}
            if(p==null)missing=true;
            probes.execute(()->probe(host,port,1500));
        }
        // An offline contact may have a new address: scan the network, at most once a minute, and only while Arcus is
        // on screen (in background reception others find this device; 254 connections a minute would only cost battery).
        if(missing&&ui!=null&&now-lastScan>60000){lastScan=now;scan();}
    }
    private void scan(){
        for(NetworkInterface n:cards())for(InterfaceAddress a:n.getInterfaceAddresses()){
            if(!(a.getAddress() instanceof Inet4Address)||!a.getAddress().isSiteLocalAddress()||a.getNetworkPrefixLength()<24)continue;
            byte[] b=a.getAddress().getAddress();int self=b[3]&255;
            for(int i=1;i<255;i++){
                if(i==self)continue;
                String host=(b[0]&255)+"."+(b[1]&255)+"."+(b[2]&255)+"."+i;
                probes.execute(()->probe(host,PORT,400));
            }
        }
    }
    private void probe(String host,int port,int connectTimeout){
        try{
            byte[] me=identity().toString().getBytes(StandardCharsets.UTF_8);
            HttpURLConnection c=(HttpURLConnection)new URL("http",host,port,ROOT+"register").openConnection(Proxy.NO_PROXY);
            try{c.setInstanceFollowRedirects(false);c.setConnectTimeout(connectTimeout);c.setReadTimeout(3000);c.setRequestMethod("POST");c.setDoOutput(true);c.setFixedLengthStreamingMode(me.length);
                try(OutputStream out=c.getOutputStream()){out.write(me);}
                if(c.getResponseCode()!=200)return;
                try(InputStream in=c.getInputStream()){byte[] body=read(in,Math.min(Math.max(c.getContentLength(),0),65536));
                    if(body.length==0){ByteArrayOutputStream all=new ByteArrayOutputStream();byte[] buf=new byte[2048];int k;while((k=in.read(buf))>0&&all.size()<65536)all.write(buf,0,k);body=all.toByteArray();}
                    remember(InetAddress.getByName(host),new JSONObject(new String(body,StandardCharsets.UTF_8)));}
            }finally{c.disconnect();}
        }catch(Exception ignored){}
    }
    void announce(boolean request)throws Exception{
        MulticastSocket ms=udp;if(ms==null)return;
        byte[] data=identity().put("announce",request).toString().getBytes(StandardCharsets.UTF_8);
        DatagramPacket packet=new DatagramPacket(data,data.length,InetAddress.getByName("224.0.0.167"),PORT);
        synchronized(ms){
            boolean sent=false;
            for(NetworkInterface n:cards())try{ms.setNetworkInterface(n);ms.send(packet);sent=true;}catch(IOException ignored){}
            if(!sent)ms.send(packet);
        }
    }
    void discover(MulticastSocket ms){
        while(!ms.isClosed())try{
            DatagramPacket pkt=new DatagramPacket(new byte[4096],4096);ms.receive(pkt);
            JSONObject j=new JSONObject(new String(pkt.getData(),0,pkt.getLength(),StandardCharsets.UTF_8));
            remember(pkt.getAddress(),j);
            if(!fingerprint.equals(j.optString("fingerprint"))&&j.optBoolean("announce")&&local(pkt.getAddress())){
                announce(false);
                // Also answer over HTTP like LocalSend: multicast replies get lost on some Wi-Fi and in virtual machines.
                Peer p=peers.get(j.optString("fingerprint"));InetAddress from=pkt.getAddress();
                if(p!=null)jobs.execute(()->{try{
                    byte[] me=identity().toString().getBytes(StandardCharsets.UTF_8);
                    remember(from,post(p,"register",me.length,new ByteArrayInputStream(me)));
                }catch(Exception ignored){}});
            }
        }catch(Exception ignored){}
    }
    synchronized void tick()throws Exception{
        long now=SystemClock.elapsedRealtime();
        // Background reception ends at its deadline even if the phone slept meanwhile (the service's own timer
        // only counts time awake, so its notification could stay long after the chosen duration).
        long deadline=Reception.deadline;
        if(background&&deadline>0&&now>=deadline)context.stopService(new Intent(context,Reception.class));
        if(offer!=null&&!offer.busy&&now-offer.last>65000){discardOffer();idle();}
        receipts.values().removeIf(o -> now-o.last>90000);
        if(peers.values().removeIf(p->now-p.seen>25000))changed();
        MulticastSocket ms=udp;if(ms==null)openUdp();else joinGroups(ms);
        probeKnown();
        announce(true);
        clipboard.update();
    }
    static byte[] read(InputStream in,int n)throws IOException{
        byte[] b=new byte[n];new DataInputStream(in).readFully(b);return b;
    }
    /** The next n bytes of in, read into buffer, as a stream. */
    static InputStream filled(InputStream in,byte[] buffer,int n)throws IOException{
        new DataInputStream(in).readFully(buffer,0,n);return new ByteArrayInputStream(buffer,0,n);
    }
    static void copy(InputStream in,OutputStream out,long length)throws IOException{
        byte[] b=new byte[65536];while(length>0){int n=in.read(b,0,(int)Math.min(b.length,length));if(n<0)throw new EOFException();out.write(b,0,n);length-=n;}
    }
    static String headers(InputStream in)throws IOException{
        ByteArrayOutputStream b=new ByteArrayOutputStream();int tail=0;
        while(b.size()<16384){int c=in.read();if(c<0)throw new EOFException();b.write(c);tail=tail<<8|c;if(tail==0x0d0a0d0a)return b.toString("US-ASCII");}
        throw new IOException("Headers too large");
    }
    static void reply(OutputStream out,int code,String body)throws IOException{
        byte[] data=body.getBytes(StandardCharsets.UTF_8);out.write(("HTTP/1.1 "+code+" "+(code==200?"OK":"Error")+"\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: "+data.length+"\r\n\r\n").getBytes(StandardCharsets.US_ASCII));out.write(data);out.flush();
    }
    synchronized void answer(Offer o,boolean yes){if(offer==o){o.approved=yes;o.decision.countDown();}}
    void handle(Socket socket){
        try(Socket s=socket){
            s.setSoTimeout(30000);InputStream in=new BufferedInputStream(s.getInputStream());OutputStream out=s.getOutputStream();
            try{
                String[] lines=headers(in).split("\r\n");String[] first=lines[0].split(" ");
                Uri url=Uri.parse(first[1]);String path=url.getPath();if(!first[0].equals("POST")||path==null||!path.startsWith(ROOT)){reply(out,404,"");return;}
                long length=0;boolean expect=false;
                for(String line:lines){int k=line.indexOf(':');if(k<1)continue;String key=line.substring(0,k),v=line.substring(k+1).trim();
                    if(key.equalsIgnoreCase("Content-Length"))length=Long.parseLong(v);
                    if(key.equalsIgnoreCase("Expect"))expect=v.equalsIgnoreCase("100-continue");
                    if(key.equalsIgnoreCase("Transfer-Encoding"))throw new IOException();
                }
                if(length<0)throw new IOException();
                String route=path.substring(ROOT.length()),host=s.getInetAddress().getHostAddress();
                if(route.equals("upload")){upload(host,url,length,expect,in,out);return;}
                if(length>65536)throw new IOException();
                if(expect)out.write("HTTP/1.1 100 Continue\r\n\r\n".getBytes());
                byte[] body=read(in,(int)length);
                if(route.equals("register")){remember(s.getInetAddress(),new JSONObject(new String(body,StandardCharsets.UTF_8)));reply(out,200,identity().toString());}
                else if(route.equals("prepare-upload"))prepare(host,new JSONObject(new String(body,StandardCharsets.UTF_8)),out);
                else if(route.equals("upload-status"))reply(out,200,receipt(host,url).toString());
                else if(route.equals("arcus-chat"))reply(out,receiveChat(host,new JSONObject(new String(body,StandardCharsets.UTF_8))),"");
                else if(route.equals("cancel")){
                    synchronized(this){if(offer==null||!host.equals(offer.host)||!offer.session.equals(url.getQueryParameter("sessionId"))){reply(out,403,"");return;}discardOffer();}
                    reply(out,200,"");idle();
                }else reply(out,404,"");
            }catch(Exception e){reply(out,400,"");}
        }catch(Exception ignored){}
    }
    void prepare(String host,JSONObject data,OutputStream out)throws Exception{
        Offer o=new Offer(host,data,prefs.getBoolean("auto",false));Home h;
        synchronized(this){if(offer!=null||sending){reply(out,409,"");return;}h=ui;if(h==null&&(!background||!o.auto||
            (Reception.deadline>0 && SystemClock.elapsedRealtime()>=Reception.deadline))){reply(out,403,"");return;}offer=o;}
        boolean accepted=false;
        try{
            if(!o.auto){h.confirm(o);o.decision.await(60,TimeUnit.SECONDS);}
            synchronized(this){if(offer!=o||(!o.auto&&!o.approved)){reply(out,403,"");return;}
                o.last=SystemClock.elapsedRealtime();
                JSONObject prepared=new JSONObject().put("sessionId",o.session).put("files",o.tokens).put("arcusReceipts",true);
                if(o.chunked)prepared.put("arcusChunkSize",CHUNK);
                reply(out,200,prepared.toString());accepted=true;}
        }finally{if(!accepted)synchronized(this){if(offer==o)offer=null;idle();}}
    }
    private void discardOffer() {
        Offer old = offer;
        offer = null;
        old.decision.countDown();
        if (old.partial != null) old.partial.delete();
    }

    private synchronized JSONObject receipt(String host, Uri uri) throws Exception {
        String session = uri.getQueryParameter("sessionId"), key = uri.getQueryParameter("fileId");
        Offer current = offer != null && offer.session.equals(session) ? offer : receipts.get(session);
        if (current == null || !current.host.equals(host) || !current.tokens.has(key) ||
            !current.tokens.getString(key).equals(uri.getQueryParameter("token"))) throw new IOException("Unknown transfer");
        Long size = current.completed.get(key);
        long offset = size != null ? size : Objects.equals(key, current.partialKey) ? current.confirmed : 0;
        return new JSONObject().put("offset", offset).put("complete", size != null);
    }

    private File availableName(String name) {
        File file = new File(inbox, name);
        int dot = name.lastIndexOf('.');
        for (int n = 1; file.exists(); n++) {
            String suffix = " (" + n + ")";
            file = new File(inbox, dot > 0 ? name.substring(0,dot)+suffix+name.substring(dot) : name+suffix);
        }
        return file;
    }

    void upload(String host, Uri uri, long length, boolean expect, InputStream in, OutputStream out) throws Exception {
        String key = uri.getQueryParameter("fileId");
        Offer current;
        JSONObject file;
        File partial;
        long offset, size;
        synchronized (this) {
            current = offer;
            if (current == null || !current.host.equals(host) ||
                !current.session.equals(uri.getQueryParameter("sessionId")) || !current.tokens.has(key) ||
                !current.tokens.getString(key).equals(uri.getQueryParameter("token")) ||
                (!current.auto && !current.approved)) { reply(out,403,""); return; }
            if (current.busy || current.completed.containsKey(key) ||
                (current.partialKey != null && !current.partialKey.equals(key))) { reply(out,409,""); return; }
            file = current.files.getJSONObject(key);
            size = file.getLong("size");
            offset = current.confirmed;
            String expectedOffset = current.chunked ? Long.toString(offset) : null;
            if (!Objects.equals(expectedOffset, uri.getQueryParameter("arcusOffset")) ||
                length != (current.chunked ? Math.min(CHUNK, size-offset) : size)) throw new IOException("Invalid upload size");
            if (current.partial == null) current.partial = File.createTempFile("arcus-part-", null, context.getCacheDir());
            partial = current.partial;
            current.partialKey = key;
            current.busy = true;
        }
        boolean committed = false;
        try {
            if (expect) {
                out.write("HTTP/1.1 100 Continue\r\n\r\n".getBytes(StandardCharsets.US_ASCII));
                out.flush();
            }
            try (OutputStream staging = new FileOutputStream(partial, true)) { copy(in, staging, length); }
            File saved = null;
            synchronized (this) {
                if (offer != current) throw new IOException("Cancelled");
                current.last = SystemClock.elapsedRealtime();
                current.confirmed = offset + length;
                if (current.confirmed == size) {
                    saved = current.conversation ? chats.attachment(current.peerId, id(), file.getString("fileName"))
                        : availableName(file.getString("fileName"));
                    if (!partial.renameTo(saved)) throw new IOException("Cannot commit file");
                    current.completed.put(key, size);
                    current.partialKey = null;
                    current.partial = null;
                    current.confirmed = 0;
                }
                if (saved != null && current.auto && !current.conversation) autoSaving.add(saved);
                if (current.completed.size() == current.files.length()) {
                    receipts.put(current.session, current);
                    if (receipts.size() > 24) receipts.remove(receipts.keySet().iterator().next());
                    offer = null;
                }
                current.busy = false;
                committed = true;
            }
            try { reply(out, 200, ""); }
            finally {
                if (saved != null) {
                    if (current.conversation) {
                        chats.add(current.peerId, current.alias, saved.getParentFile().getName(), false, Chats.kind(saved.getName()),
                            saved.getName(), size, saved);
                        markUnread(current.peerId);
                        Notify.message(context, this, current.peerId, current.alias, saved.getName());
                        changed();
                    } else {
                        report(tr("Received: ", "Recibido: ", "已收到：") + saved.getName());
                        Notify.fileReceived(context, this, saved.getName());
                    }
                    if (current.auto && !current.conversation) {
                        File received = saved;
                        jobs.execute(() -> {
                            try { Storage.save(context,prefs,received); }
                            catch (Exception e) { report(tr("Save manually: ", "Guardar manualmente: ", "请手动保存：") + received.getName()); }
                            finally { autoSaving.remove(received); changed(); }
                        });
                    }
                }
            }
        } finally {
            synchronized (this) {
                if (!committed && offer == current) discardOffer();
                idle();
            }
        }
    }
    JSONObject metadata(Uri uri,String key)throws Exception{
        try(Cursor c=context.getContentResolver().query(uri,new String[]{OpenableColumns.DISPLAY_NAME,OpenableColumns.SIZE},null,null,null)){
            if(c==null||!c.moveToFirst()||c.isNull(1))throw new IOException("Unknown file size");
            String name=c.getString(0);long size=c.getLong(1);if(name==null||!validName(name)||size<0)throw new IOException("Invalid file");
            return new JSONObject().put("id",key).put("fileName",name).put("size",size).put("fileType",mime(uri,name));
        }
    }
    /** Real MIME type, so receivers show photos and videos as such instead of as plain files. */
    String mime(Uri uri,String name){
        String type=null;try{type=context.getContentResolver().getType(uri);}catch(Exception ignored){}
        if(type==null||type.isEmpty()||type.equals("application/octet-stream"))type=mimeFor(name);
        return type;
    }
    static String mimeFor(String name){
        int dot=name.lastIndexOf('.');String ext=dot<0?"":name.substring(dot+1).toLowerCase(Locale.ROOT);
        if(ext.matches("jpe|jfif|pjpeg"))return "image/jpeg";
        String type=android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext);
        return type==null?"application/octet-stream":type;
    }
    JSONObject post(Peer peer,String route,long size,InputStream input)throws Exception{
        HttpURLConnection c=(HttpURLConnection)new URL("http",peer.host,peer.port,ROOT+route).openConnection(Proxy.NO_PROXY);
        try{c.setInstanceFollowRedirects(false);c.setConnectTimeout(6000);c.setReadTimeout(70000);c.setRequestMethod("POST");c.setDoOutput(true);c.setFixedLengthStreamingMode(size);
            try(OutputStream out=c.getOutputStream()){copy(input,out,size);}
            if(c.getResponseCode()!=200)throw new IOException("HTTP "+c.getResponseCode());
            try(InputStream in=c.getInputStream()){ByteArrayOutputStream b=new ByteArrayOutputStream();byte[] bytes=new byte[2048];int n;
                while((n=in.read(bytes))!=-1){if(b.size()+n>65536)throw new IOException();b.write(bytes,0,n);}
                return b.size()==0?new JSONObject():new JSONObject(b.toString("UTF-8"));}
        }finally{c.disconnect();}
    }
    private boolean confirmed(Peer peer, String query, long offset, long size) {
        for (int delay : new int[]{0,250,750}) {
            try {
                if (delay > 0) Thread.sleep(delay);
                JSONObject reply = post(peer, "upload-status"+query, 0, new ByteArrayInputStream(new byte[0]));
                if (reply.optLong("offset", -1) == offset && reply.optBoolean("complete") == (offset == size)) return true;
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                return false;
            } catch (Exception ignored) {}
        }
        return false;
    }

    private void archive(Peer peer,Uri uri,String name,long size){
        String msg=id();File copy=chats.attachment(peer.id,msg,name);
        try(InputStream in=context.getContentResolver().openInputStream(uri);OutputStream out=new FileOutputStream(copy)){
            if(in==null)throw new IOException("unreadable");copy(in,out,size);
            chats.add(peer.id,peer.name,msg,true,Chats.kind(name),name,size,copy);changed();
        }catch(Exception e){copy.delete();}
    }
    /** Arcus chat message from a nearby device; returns the HTTP status. */
    int receiveChat(String host,JSONObject m){
        String msg=m.optString("id"),sender=m.optString("sender"),text=m.optString("text");
        if(!msg.matches("(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")||text.trim().isEmpty()||
            text.getBytes(StandardCharsets.UTF_8).length>4096)return 400;
        Peer p=peers.get(sender);
        if(p==null||!p.chat||!p.host.equals(host))return 403;
        if(chats.add(sender,p.name,msg.toLowerCase(Locale.ROOT),false,"text",text,text.length(),null)){
            markUnread(sender);Notify.message(context,this,sender,p.name,text);changed();
        }
        return 200;
    }
    /** Sends a chat message after confirming the peer still speaks Arcus chat. */
    boolean sendChat(Peer peer,String text){
        try{
            byte[] me=identity().toString().getBytes(StandardCharsets.UTF_8);
            JSONObject remote=post(peer,"register",me.length,new ByteArrayInputStream(me));
            if(!peer.id.equals(remote.optString("fingerprint"))||!remote.optBoolean("arcusChat"))return false;
            String msg=id();
            byte[] body=new JSONObject().put("id",msg).put("sender",fingerprint).put("text",text).toString().getBytes(StandardCharsets.UTF_8);
            post(peer,"arcus-chat",body.length,new ByteArrayInputStream(body));
            chats.add(peer.id,peer.name,msg,true,"text",text,text.length(),null);changed();
            return true;
        }catch(Exception e){return false;}
    }
    /** Why a send failed, in words for the user where the reason is a usual one. */
    private String failure(Exception e){
        String m=e.getMessage();
        if("HTTP 403".equals(m))return tr("the other device declined or is not receiving right now","el otro dispositivo lo rechazó o no está recibiendo ahora","对方拒绝了，或当前没有在接收");
        if("HTTP 409".equals(m))return tr("the other device is busy with another transfer","el otro dispositivo está ocupado con otro envío","对方正在进行另一项传输");
        if(e instanceof ConnectException||e instanceof SocketTimeoutException||e instanceof NoRouteToHostException)
            return tr("the other device can't be reached","no se puede conectar con el otro dispositivo","无法连接到对方设备");
        return m!=null?m:e.getClass().getSimpleName();
    }
    /** Starts sending; false when another transfer (either way) is still running, so nothing was sent. */
    synchronized boolean send(Peer peer,List<Uri> uris,boolean conversation){
        if(sending||offer!=null||uris.isEmpty()||uris.size()>30)return false;sending=true;
        jobs.execute(()->{String session=null;byte[] buffer=null;try{
            JSONObject files=new JSONObject();List<String> keys=new ArrayList<>();for(Uri u:uris){String k=id();keys.add(k);files.put(k,metadata(u,k));}
            byte[] req=new JSONObject().put("info",identity()).put("files",files).put("arcusChunked",true).put("arcusChat",conversation&&peer.chat).toString().getBytes(StandardCharsets.UTF_8);
            report(tr("Waiting for receiver…","Esperando al receptor…","等待对方接收…"));JSONObject resp=post(peer,"prepare-upload",req.length,new ByteArrayInputStream(req));
            session=resp.getString("sessionId");JSONObject tokens=resp.getJSONObject("files");int chunk=resp.optInt("arcusChunkSize",0);
            if(chunk<0||chunk>4194304)throw new IOException("Invalid chunk size");
            for(int i=0;i<uris.size();i++){String k=keys.get(i);JSONObject f=files.getJSONObject(k);long size=f.getLong("size"),offset=0;
                String query="?sessionId="+Uri.encode(session)+"&fileId="+k+"&token="+Uri.encode(tokens.getString(k));report(tr("Sending: ","Enviando: ","正在发送：")+f.getString("fileName"));
                try(InputStream in=context.getContentResolver().openInputStream(uris.get(i))){if(in==null)throw new IOException("Cannot read "+f.getString("fileName"));
                  do{long len=chunk==0?size:Math.min(chunk,size-offset);
                    // One chunk buffer for the whole transfer instead of a new 4 MiB array per chunk.
                    if(chunk>0&&buffer==null)buffer=new byte[chunk];
                    InputStream body = chunk == 0 ? in : filled(in,buffer,(int)len);
                    try { post(peer,"upload"+query+(chunk==0?"":"&arcusOffset="+offset),len,body); }
                    catch (Exception original) {
                        if (!resp.optBoolean("arcusReceipts") || !confirmed(peer, query, offset+len, size)) throw original;
                    }
                    offset+=len;}while(offset<size);}
                if(conversation&&peer.chat)archive(peer,uris.get(i),f.getString("fileName"),size);
            }
            report(tr("Sent to ","Enviado a ","已发送给 ")+peer.name);
        }catch(Exception e){if(session!=null)try{post(peer,"cancel?sessionId="+Uri.encode(session),0,new ByteArrayInputStream(new byte[0]));}catch(Exception ignored){}
            report(tr("Send failed: ","Error al enviar: ","发送失败：")+failure(e));
        }finally{sending=false;idle();}});
        return true;
    }
}
