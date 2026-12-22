package app.arcus.transfer;

import android.net.Uri;
import com.sun.net.httpserver.*;
import org.json.*;
import javax.net.ssl.*;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.security.cert.X509Certificate;
import java.util.*;
import java.util.concurrent.*;

/** A stand-in for official LocalSend with default settings: self-signed HTTPS, version 2.1, answers without port and protocol, null fields. */
public class LocalSendTest {
    static class Ls {
        volatile boolean mismatch;
        final List<String> sent=Collections.synchronizedList(new ArrayList<>()),said=Collections.synchronizedList(new ArrayList<>());
        final List<X509Certificate> seen=Collections.synchronizedList(new ArrayList<>());
        final HttpsServer s;
        final String print;
        final int port;
        final List<String> calls=Collections.synchronizedList(new ArrayList<>());
        final Map<String,byte[]> got=new ConcurrentHashMap<>();
        volatile int code=200;
        volatile Set<String> take;
        volatile boolean lie;
        Ls()throws Exception {
            KeyStore k=KeyStore.getInstance("PKCS12");
            k.load(null,null);
            LanTls.Identity own=LanTls.Identity.create();
            k.setKeyEntry("k",own.getPrivateKey("k"),"changeit".toCharArray(),own.getCertificateChain("k"));
            print=LanTls.fingerprint((X509Certificate)k.getCertificate("k")).toUpperCase();
            KeyManagerFactory f=KeyManagerFactory.getInstance("SunX509");
            f.init(k,"changeit".toCharArray());
            SSLContext c=SSLContext.getInstance("TLS");
            c.init(f.getKeyManagers(),new TrustManager[]{new X509ExtendedTrustManager() {
                public void checkClientTrusted(X509Certificate[] x,String t) { seen.add(x[0]); }
                public void checkClientTrusted(X509Certificate[] x,String t,Socket s) { seen.add(x[0]); }
                public void checkClientTrusted(X509Certificate[] x,String t,SSLEngine e) { seen.add(x[0]); }
                public void checkServerTrusted(X509Certificate[] x,String t) {}
                public void checkServerTrusted(X509Certificate[] x,String t,Socket s) {}
                public void checkServerTrusted(X509Certificate[] x,String t,SSLEngine e) {}
                public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
            }
            },null);
            s=HttpsServer.create(new InetSocketAddress("127.0.0.1",0),0);
            s.setHttpsConfigurator(new HttpsConfigurator(c) {
                @Override public void configure(HttpsParameters p) {
                    SSLParameters q=c.getDefaultSSLParameters();
                    q.setNeedClientAuth(true);
                    p.setSSLParameters(q);
                }
            });
            s.setExecutor(Executors.newCachedThreadPool());
            port=s.getAddress().getPort();
            s.createContext("/",this::on);
            s.start();
        }
        void on(HttpExchange x)throws IOException {
            byte[] body=x.getRequestBody().readAllBytes();
            String p=x.getRequestURI().getPath().replaceFirst(".*/v2/","");
            calls.add(p);
            String q=x.getRequestURI().getQuery();
            byte[] out={};
            int st=200;
            try {
                if(p.equals("register"))said.add(new JSONObject(new String(body,StandardCharsets.UTF_8)).getString("fingerprint"));
                if(p.equals("register"))out=("{\"alias\":\"LocalSend PC\",\"version\":\"2.1\",\"deviceModel\":null,\"deviceType\":null,\"fingerprint\":\""+(lie?"somebody-else":print)+"\",\"download\":false}").getBytes();
                else if(p.equals("prepare-upload")) {
                    st=code;
                    String cert=LanTls.fingerprint((X509Certificate)((HttpsExchange)x).getSSLSession().getPeerCertificates()[0]),said=new JSONObject(new String(body,StandardCharsets.UTF_8)).getJSONObject("info").getString("fingerprint");
                    sent.add(said);
                    if(mismatch||!said.equalsIgnoreCase(cert)) {
                        st=403;
                        out="{\"message\":\"Fingerprint does not match the client certificate\"}".getBytes();
                    }
                    if(st==200) {
                        JSONObject files=new JSONObject(new String(body,StandardCharsets.UTF_8)).getJSONObject("files"),t=new JSONObject();
                        for(String k:files.keySet()) {
                            String n=files.getJSONObject(k).getString("fileName");
                            if(take==null||take.contains(n))t.put(k,n);
                        }
                        out=new JSONObject().put("sessionId","s1").put("files",t).toString().getBytes(StandardCharsets.UTF_8);
                    }
                }
                else if(p.equals("upload"))for(String a:q.split("&"))if(a.startsWith("token="))got.put(a.substring(6).replace('+',' '),body);
            } catch(Exception e) { st=500; }
            x.sendResponseHeaders(st,st==204||out.length==0?-1:out.length);
            if(out.length>0)x.getResponseBody().write(out);
            x.close();
        }
        JSONObject hello()throws Exception {
            return new JSONObject().put("alias","LocalSend PC").put("version","2.1").put("deviceModel",JSONObject.NULL).put("deviceType",JSONObject.NULL).put("fingerprint",print).put("port",port).put("protocol","https").put("download",false).put("announce",true);
        }
    }
    static void check(boolean b,String w) { LinkTest.check(b,w); }
    static String send(Link a,Link.Peer p,List<Uri> u)throws Exception {
        a.ui.told.clear();
        check(a.send(p,u,false),"starts");
        LinkTest.until(()->!a.sending,15000);
        return a.status;
    }
    public static void main(String[] z)throws Exception {
        Link a=LinkTest.device();
        InetAddress lo=InetAddress.getByName("127.0.0.1");
        Ls ls=new Ls(),other=new Ls();
        String id=ls.print.toLowerCase();
        byte[] big=new byte[6_000_000];
        new Random(3).nextBytes(big);
        List<Uri> u=List.of(a.context.resolver.add("c://1","大 照片.jpg",(long)big.length,big),a.context.resolver.add("c://2","b.txt",0L,new byte[0]));
        // announcement → listed → register over the pinned connection, whose answer keeps it listed
        DatagramSocket d=new DatagramSocket();
        byte[] j=ls.hello().toString().getBytes();
        d.send(new DatagramPacket(j,j.length,lo,Link.PORT));
        check(LinkTest.until(()->a.peers.containsKey(id)&&ls.calls.contains("register"),4000),"announced over https: listed and asked");
        Thread.sleep(300);
        Link.Peer p=a.peers.get(id);
        check(p!=null&&p.tls&&p.port==ls.port&&p.name.equals("LocalSend PC")&&!p.chat,"answer without port and protocol keeps the device");
        check(a.peers.size()==1,"one entry, whatever the case of the fingerprint: "+a.peers.size());
        ls.lie=true;
        a.peers.clear();
        d.send(new DatagramPacket(j,j.length,lo,Link.PORT));
        LinkTest.until(()->Collections.frequency(ls.calls,"register")>1,3000);
        Thread.sleep(200);
        check(a.peers.keySet().equals(Set.of(id)),"the certificate decides, not the text of the answer");
        ls.lie=false;
        check(a.remember(lo,ls.hello().put("protocol","http"))==null&&a.peers.get(id).tls,"no downgrade to http");
        // versions and protocols
        for(String v:new String[]{"2","2.0","2.1","2.2"})check(a.remember(lo,new JSONObject().put("alias","x").put("fingerprint","v"+v).put("version",v).put("port",5).put("protocol","http"))!=null,"version "+v);
        for(String v:new String[]{"1.0","3.0","20","2x",""})check(a.remember(lo,new JSONObject().put("alias","x").put("fingerprint","w").put("version",v).put("port",5).put("protocol","http"))==null,"version '"+v+"' refused");
        check(a.remember(lo,new JSONObject().put("alias","x").put("fingerprint","w").put("version","2.0").put("port",5).put("protocol","ftp"))==null,"other protocol refused");
        check(a.remember(lo,new JSONObject().put("alias","x").put("fingerprint",UUID.randomUUID().toString()).put("version","2.0").put("port",5).put("protocol","https"))==null,"https without a certificate fingerprint refused");
        // files
        String s=send(a,p,u);
        check(s.equals("Sent to LocalSend PC")&&Arrays.equals(ls.got.get("大 照片.jpg"),big)&&ls.got.get("b.txt").length==0,"files over https: "+s);
        ls.got.clear();
        ls.take=Set.of("b.txt");
        s=send(a,p,u);
        check(s.equals("LocalSend PC took 1 of 2 files")&&ls.got.size()==1&&a.ui.told.contains(s),"partial: "+s);
        ls.take=Set.of();
        s=send(a,p,u);
        check(s.equals("LocalSend PC did not take any files"),"none in a 200: "+s);
        ls.take=null;
        ls.calls.clear();
        ls.code=204;
        s=send(a,p,u);
        check(s.equals("LocalSend PC did not take any files")&&!ls.calls.contains("upload"),"204: "+s);
        ls.code=401;
        s=send(a,p,u);
        check(s.contains("PIN"),"401: "+s);
        ls.code=403;
        s=send(a,p,u);
        check(s.contains("declined"),"403: "+s);
        ls.code=409;
        s=send(a,p,u);
        check(s.contains("busy"),"409: "+s);
        ls.code=429;
        s=send(a,p,u);
        check(s.contains("too many"),"429: "+s);
        ls.code=200;
        ls.mismatch=true;
        s=send(a,p,u);
        check(s.contains("no secure connection"),"403 for the certificate is not 'declined': "+s);
        ls.mismatch=false;
        // another device answers at that address: nothing may reach it
        other.calls.clear();
        s=send(a,new Link.Peer("127.0.0.1",ls.hello().put("port",other.port)),u);
        check(other.calls.isEmpty()&&s.contains("secure"),"wrong certificate: "+s+" requests seen: "+other.calls);
        // a LocalSend sender over our plain HTTP: prepare-upload info 2.1/https, optional fields null
        JSONObject f=new JSONObject().put("f1",new JSONObject().put("id","f1").put("fileName","👨‍👩‍👧 ❤️.jpg").put("size",3).put("fileType","image/jpeg").put("sha256",JSONObject.NULL).put("preview",JSONObject.NULL));
        Socket r=LinkTest.raw(a,"prepare-upload",new JSONObject().put("info",ls.hello()).put("files",f).toString());
        Link.Offer o=a.ui.asked.poll(4,TimeUnit.SECONDS);
        check(o!=null&&!o.conversation,"LocalSend 2.1/https as sender is asked about, emoji name valid");
        if(o!=null) {
            a.answer(o,true);
            check(LinkTest.code(r)==200,"accepted");
            Socket up=LinkTest.raw(a,"upload?sessionId="+o.session+"&fileId=f1&token="+o.tokens.getString("f1"),"abc");
            check(LinkTest.code(up)==200&&LinkTest.until(()->new File(a.inbox,"👨‍👩‍👧 ❤️.jpg").exists(),2000),"received");
        }
        for(String n:new String[]{"dir/a.txt","a\u202egpj.exe","a\u2066b.txt","a\\b",".."}) {
            f.getJSONObject("f1").put("fileName",n);
            check(LinkTest.code(LinkTest.raw(a,"prepare-upload",new JSONObject().put("info",ls.hello()).put("files",f).toString()))==400,"refused name with 400: "+n.replace("\u202e","<RLO>"));
        }
        // our certificate: always the same one, kept across restarts, made again when damaged, another one per device
        X509Certificate mine=(X509Certificate)ls.seen.get(0);
        check(ls.seen.stream().allMatch(mine::equals),"one certificate for every connection");
        mine.verify(mine.getPublicKey());
        mine.checkValidity();
        check(mine.getSubjectX500Principal().getName().equals("CN=Arcus")&&mine.getSerialNumber().signum()>0&&mine.getVersion()==3,"CN, serial, version");
        String own=LanTls.fingerprint(mine);
        check(!ls.said.isEmpty()&&ls.said.stream().allMatch(a.fingerprint::equals),"register over https says the usual fingerprint");
        check(!ls.sent.isEmpty()&&ls.sent.stream().allMatch(own.toUpperCase()::equals),"prepare-upload over https says the certificate's, upper case");
        check(a.identity().getString("fingerprint").equals(a.fingerprint)&&!a.fingerprint.equalsIgnoreCase(own)&&a.identity().getString("protocol").equals("http"),"announcements and http unchanged");
        for(String f2:new String[]{own,own.toUpperCase()})for(String pr:new String[]{"http","https"})check(a.remember(lo,new JSONObject().put("alias","me").put("fingerprint",f2).put("version","2.0").put("port",5).put("protocol",pr))==null,"ourselves by our certificate, "+pr);
        LanTls fresh=new LanTls(a.context.getNoBackupFilesDir());
        check(fresh.own(own)&&!fresh.own(id),"recognised after a restart too");
        File none0=java.nio.file.Files.createTempDirectory("n").toFile();
        check(!new LanTls(none0).own(own)&&none0.list().length==0,"asking does not create one");
        File kept=new File(a.context.getNoBackupFilesDir(),"lan-identity");
        check(java.nio.file.attribute.PosixFilePermissions.toString(java.nio.file.Files.getPosixFilePermissions(kept.toPath())).equals("rw-------")&&kept.getParentFile().list().length==1,"kept privately");
        check(new LanTls(kept.getParentFile()).identity().certificate.equals(mine),"the same after a restart");
        byte[] saved=java.nio.file.Files.readAllBytes(kept.toPath());
        for(byte[] bad:new byte[][]{{},Arrays.copyOf(saved,40),"garbage garbage".getBytes()}) {
            java.nio.file.Files.write(kept.toPath(),bad);
            X509Certificate again=new LanTls(kept.getParentFile()).identity().certificate;
            check(!again.equals(mine)&&new LanTls(kept.getParentFile()).identity().certificate.equals(again),"damaged ("+bad.length+" bytes): made again and kept");
        }
        check(new LanTls(new File("/nonexistent")).identity().certificate!=null,"works without room to keep it");
        for(int i=0;i<300;i++) {
            X509Certificate x=LanTls.Identity.create().certificate;
            x.verify(x.getPublicKey());
            if(x.getSerialNumber().signum()<1)throw new Exception("serial");
        }
        check(true,"300 certificates parse and verify");
        java.security.Provider[] all=java.security.Security.getProviders();
        for(java.security.Provider x:all)java.security.Security.removeProvider(x.getName());
        Exception none=null;
        try { new LanTls(new File("/nonexistent")).identity(); } catch(Exception e) { none=e; } finally { for(java.security.Provider x:all)java.security.Security.addProvider(x); }
        check(none instanceof javax.net.ssl.SSLException&&a.failure(none).contains("no secure connection"),"cannot be made: "+(none==null?null:a.failure(none)));
        System.exit(LinkTest.done());
    }
}
