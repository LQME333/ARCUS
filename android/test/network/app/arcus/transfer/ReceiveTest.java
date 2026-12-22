package app.arcus.transfer;

import java.io.*;
import java.net.*;
import java.nio.file.Files;
import java.util.*;
import java.util.concurrent.*;
import org.json.*;

/** What LocalSend 1.19.2 sends when it uploads, byte for byte, from a raw socket. */
public class ReceiveTest {
    static Link a;
    static void check(boolean b,String w) { LinkTest.check(b,w); }
    static final byte[] CRLF={13,10};
    static String head(String s,String k,String t,String te) {
        return "POST /api/localsend/v2/upload?sessionId="+s+"&fileId="+k+"&token="+t+" HTTP/1.1\r\naccept: */*\r\nhost: 127.0.0.1:"+a.httpPort+"\r\n"+te+"\r\n";
    }
    static final String TE="transfer-encoding: chunked\r\n";
    static byte[] body(byte[] d,int chunk)throws Exception {
        ByteArrayOutputStream b=new ByteArrayOutputStream();
        for(int i=0;i<d.length;i+=chunk) {
            int n=Math.min(chunk,d.length-i);
            b.write((Integer.toHexString(n)+"\r\n").getBytes());
            b.write(d,i,n);
            b.write(CRLF);
        }
        b.write("0\r\n\r\n".getBytes());
        return b.toByteArray();
    }
    static Socket open()throws Exception {
        Socket s=new Socket("127.0.0.1",a.httpPort);
        s.setTcpNoDelay(true);
        s.setSoTimeout(20000);
        return s;
    }
    static void put(Socket s,byte[] b)throws Exception {
        try {
            s.getOutputStream().write(b);
            s.getOutputStream().flush();
        } catch(SocketException refusedAlready) {}
    }
    static int code(Socket s) {
        try { return LinkTest.code(s); } catch(Exception e) { return -2; }
    }
    static Link.Offer offer(boolean chunkedJson,Object... f)throws Exception {
        a.ui.asked.clear();
        JSONObject files=new JSONObject();
        for(int i=0;i<f.length;i+=2) {
            String k="0b5e7c1a-0000-4000-8000-00000000000"+Integer.toHexString(i/2/16)+Integer.toHexString(i/2%16);
            files.put(k,new JSONObject().put("id",k).put("fileName",f[i]).put("size",f[i+1]).put("fileType","text/plain"));
        }
        String j=new JSONObject().put("info",new JSONObject().put("alias","MBA").put("version","2.2").put("deviceModel","macOS").put("deviceType","desktop").put("fingerprint","AB".repeat(32)).put("port",53317).put("protocol","https").put("download",false)).put("files",files).toString();
        Socket s=open();
        byte[] b=j.getBytes("UTF-8");
        put(s,("POST /api/localsend/v2/prepare-upload HTTP/1.1\r\n"+(chunkedJson?TE:"content-length: "+b.length+"\r\n")+"\r\n").getBytes());
        put(s,chunkedJson?body(b,100):b);
        Link.Offer o=a.ui.asked.poll(3,TimeUnit.SECONDS);
        if(o==null) {
            check(false,"asked: "+code(s));
            return null;
        }
        a.answer(o,true);
        if(code(s)!=200)check(false,"accepted");
        return o;
    }
    static List<String> keys(Link.Offer o) {
        List<String> l=new ArrayList<>(o.files.keySet());
        Collections.sort(l);
        return l;
    }
    static byte[] h(Link.Offer o,int i,String te)throws Exception {
        String k=keys(o).get(i);
        return head(o.session,k,o.tokens.getString(k),te).getBytes();
    }
    static int parts() {
        return a.context.getCacheDir().listFiles((d,n)->n.startsWith("arcus-part-")).length;
    }
    static byte[] got(String n)throws Exception {
        File f=new File(a.inbox,n);
        return f.exists()?Files.readAllBytes(f.toPath()):null;
    }
    static boolean over() {
        try {
            var f=Link.class.getDeclaredField("offer");
            f.setAccessible(true);
            return f.get(a)==null;
        } catch(Exception e) { throw new RuntimeException(e); }
    }
    static void end()throws Exception { if(!over()){LinkTest.call(a,"discardOffer");} }
    static boolean clean()throws Exception { return LinkTest.until(()->over()&&parts()==0,4000); }
    public static void main(String[] z)throws Exception {
        a=LinkTest.device();
        Random r=new Random(9);
        byte[] big=new byte[1_300_000];
        r.nextBytes(big);
        byte[] hello="hello\n".getBytes();
        // one after another, an empty one, one over 1 MB cut at awkward places (inside sizes, between CR and LF)
        Link.Offer o=offer(false,"a.txt",6,"empty.txt",0,"big 照片.bin",big.length);
        Socket s=open();
        put(s,h(o,0,TE));
        put(s,"6\r\nhello\n\r\n0\r\n\r\n".getBytes());
        int c=code(s);
        check(c==200&&Arrays.equals(got("a.txt"),hello),"small file as LocalSend sends it: "+c);
        s=open();
        put(s,h(o,1,TE));
        put(s,"0\r\n\r\n".getBytes());
        c=code(s);
        check(c==200&&got("empty.txt")!=null&&got("empty.txt").length==0,"empty file: "+c);
        s=open();
        byte[] all=body(big,0x80000),hd=h(o,2,TE);
        put(s,hd);
        int[] cuts={1,3,5,6,7,8,0x80000+7,0x80000+8,0x80000+9,0x80000+10,0x80000+12,0x80000+17,all.length-6,all.length-5,all.length-4,all.length-3,all.length-2,all.length-1,all.length};
        int at=0;
        try {
            for(int x:cuts) {
                put(s,Arrays.copyOfRange(all,at,x));
                at=x;
                Thread.sleep(8);
            }
        } catch(IOException e) {}
        c=code(s);
        check(c==200&&Arrays.equals(got("big 照片.bin"),big),"1.3 MB cut at awkward places: "+c);
        check(clean(),"session over, nothing left behind");
        end();
        // in parallel: the big one starts first, the small one ends first
        for(boolean cl:new boolean[]{false,true}) {
            o=offer(false,"big"+cl+".bin",big.length,"small"+cl+".txt",6,"last"+cl+".txt",6);
            all=cl?big:body(big,0x80000);
            Socket b1=open();
            put(b1,h(o,0,cl?"content-length: "+big.length+"\r\n":TE));
            put(b1,Arrays.copyOf(all,600000));
            Thread.sleep(150);
            s=open();
            put(s,h(o,1,cl?"content-length: 6\r\n":TE));
            put(s,cl?hello:"6\r\nhello\n\r\n0\r\n\r\n".getBytes());
            c=code(s);
            check(c==200&&Arrays.equals(got("small"+cl+".txt"),hello)&&got("big"+cl+".bin")==null,"small one ends while the big one is on its way: "+c);
            s=open();
            put(s,h(o,0,TE));
            c=code(s);
            check(c==409,"the same file twice at once: "+c);
            s=open();
            put(s,h(o,1,TE));
            c=code(s);
            check(c==409,"a finished file again: "+c);
            check(a.transferring()&&!over(),"still transferring");
            try { put(b1,Arrays.copyOfRange(all,600000,all.length)); } catch(IOException e) {}
            c=code(b1);
            check(c==200&&Arrays.equals(got("big"+cl+".bin"),big),"the big one arrives whole: "+c);
            check(!over(),"not over before the last file");
            s=open();
            put(s,h(o,2,TE));
            put(s,"6\r\nhello\n\r\n0\r\n\r\n".getBytes());
            c=code(s);
            check(c==200&&clean()&&!a.transferring(),"last file, session over: "+c);
            end();
        }
        // 30 at once, all open before any of them ends
        Object[] f=new Object[60];
        for(int i=0;i<30;i++) {
            f[2*i]="same.txt";
            f[2*i+1]=100000;
        }
        o=offer(false,f);
        List<Socket> ss=new ArrayList<>();
        for(int i=0;i<30;i++) {
            s=open();
            put(s,h(o,i,TE));
            put(s,"C350\r\n".getBytes());
            ss.add(s);
        }
        Thread.sleep(300);
        int ok=0;
        Set<Integer> marks=new TreeSet<>();
        for(int i=0;i<30;i++) {
            byte[] d=new byte[50000];
            Arrays.fill(d,(byte)i);
            try {
                put(ss.get(i),d);
                put(ss.get(i),"\r\nc350;x=1\r\n".getBytes());
                put(ss.get(i),d);
                put(ss.get(i),"\r\n0\r\nTrailer: 1\r\n\r\n".getBytes());
            } catch(IOException e) {}
        }
        for(Socket x:ss)if(code(x)==200)ok++;
        for(File x:a.inbox.listFiles((d,n)->n.startsWith("same"))) {
            byte[] d=Files.readAllBytes(x.toPath());
            boolean one=d.length==100000;
            for(byte q:d)one&=q==d[0];
            if(one)marks.add((int)d[0]);
        }
        check(ok==30&&marks.size()==30&&clean(),"30 files at once, same name: "+ok+" answers, "+marks.size()+" whole");
        end();
        // wrong bodies: refused, and nothing of the whole session stays behind, also not the other file on its way
        LinkedHashMap<String,String> bad=new LinkedHashMap<>();
        bad.put("too long","7\r\nhello\n!\r\n0\r\n\r\n");
        bad.put("too long, second chunk","6\r\nhello\n\r\n1\r\n!\r\n0\r\n\r\n");
        bad.put("too short","5\r\nhello\r\n0\r\n\r\n");
        bad.put("negative size","-6\r\nhello\n\r\n0\r\n\r\n");
        bad.put("+6","+6\r\nhello\n\r\n0\r\n\r\n");
        bad.put("0x6","0x6\r\nhello\n\r\n0\r\n\r\n");
        bad.put("space after size","6 \r\nhello\n\r\n0\r\n\r\n");
        bad.put("no size","\r\nhello\n\r\n0\r\n\r\n");
        bad.put("bare LF","6\nhello\n\n0\n\n");
        bad.put("no CRLF after the data","6\r\nhello\n0\r\n\r\n");
        bad.put("huge size","ffffffffffffffffff\r\nhello\n\r\n0\r\n\r\n");
        bad.put("endless size line","6;"+"x".repeat(400)+"\r\nhello\n\r\n0\r\n\r\n");
        bad.put("endless trailers","6\r\nhello\n\r\n0\r\n"+("T: "+"y".repeat(100)+"\r\n").repeat(100)+"\r\n");
        for(var e:bad.entrySet()) {
            o=offer(false,"x.txt",6,"other.bin",big.length);
            a.ui.told.clear();
            Socket other=open();
            put(other,h(o,1,TE));
            put(other,Arrays.copyOf(body(big,0x80000),100000));
            Thread.sleep(40);
            s=open();
            try {
                put(s,h(o,0,TE));
                put(s,e.getValue().getBytes());
            } catch(IOException x) {}
            c=code(s);
            boolean cl=clean();
            try {
                for(int i=0;i<20;i++) {
                    put(other,new byte[20000]);
                    Thread.sleep(2);
                }
            } catch(IOException x) {}
            int c2=code(other);
            long told=a.ui.told.stream().filter(t->t.contains("interrupted")).count();
            check(c!=200&&c2!=200&&cl&&parts()==0&&got("x.txt")==null&&got("other.bin")==null&&told==1,e.getKey()+": "+c+", other "+c2+", told "+told);
            end();
        }
        // the sender disappears in the middle, or cancels
        o=offer(false,"x.txt",6,"other.bin",big.length);
        a.ui.told.clear();
        Socket other=open();
        put(other,h(o,1,TE));
        put(other,"80000\r\nabc".getBytes());
        Thread.sleep(100);
        check(parts()==1,"on its way");
        other.close();
        check(clean()&&a.ui.told.stream().anyMatch(t->t.contains("interrupted")),"sender disappears: "+a.ui.told);
        end();
        o=offer(false,"x.bin",big.length,"y.bin",big.length);
        Socket p1=open(),p2=open();
        put(p1,h(o,0,TE));
        put(p1,"80000\r\nabc".getBytes());
        put(p2,h(o,1,TE));
        put(p2,"80000\r\nabc".getBytes());
        Thread.sleep(100);
        check(parts()==2,"two on their way: "+parts());
        s=LinkTest.raw(a,"cancel?sessionId="+o.session,"");
        c=code(s);
        check(c==200&&clean(),"cancel cleans both: "+c);
        try {
            put(p1,new byte[100000]);
            put(p2,new byte[100000]);
        } catch(IOException e) {}
        check(code(p1)!=200&&code(p2)!=200&&parts()==0,"and both stop");
        end();
        // two lengths, or an encoding Arcus does not know: 400, and the transfer itself goes on
        String[] te={"content-length: 6\r\n"+TE,TE+"content-length: 6\r\n",TE+TE,"transfer-encoding: gzip\r\n","transfer-encoding: gzip, chunked\r\n","transfer-encoding: chunked, chunked\r\n","transfer-encoding: identity\r\n","transfer-encoding:\r\n","transfer-encoding : chunked\r\n","x: y\r\n transfer-encoding: chunked\r\n","transfer-encoding: xchunked\r\n","content-length: 6\r\ncontent-length: 6\r\n","content-length: +6\r\n","content-length: 6, 6\r\n"};
        o=offer(false,"smug.txt",6);
        for(String t:te) {
            s=open();
            put(s,h(o,0,t));
            try {
                put(s,t.contains("hunked")||t.contains("gzip")||t.contains("ident")?"6\r\nhello\n\r\n0\r\n\r\n".getBytes():hello);
            } catch(IOException e) {}
            c=code(s);
            check(c==400&&got("smug.txt")==null&&parts()==0,"refused: "+t.replace("\r\n","|")+" "+c);
        }
        s=open();
        put(s,h(o,0,"Transfer-Encoding: Chunked\r\nExpect: 100-continue\r\n"));
        BufferedReader br=new BufferedReader(new InputStreamReader(s.getInputStream()));
        String l1="";
        try {
            l1=br.readLine();
            br.readLine();
            put(s,"6\r\nhello\n\r\n0\r\n\r\n".getBytes());
            l1+=" "+br.readLine();
        } catch(Exception e) {}
        check(l1.contains("100 Continue")&&l1.contains("200")&&Arrays.equals(got("smug.txt"),hello),"then the right one, with 100-continue: "+l1);
        end();
        // the other routes
        o=offer(true,"j.txt",6);
        check(o!=null,"prepare-upload with a chunked body");
        if(o!=null) {
            s=open();
            put(s,h(o,0,"content-length: 6\r\n"));
            put(s,hello);
            c=code(s);
            check(c==200&&Arrays.equals(got("j.txt"),hello)&&clean(),"old sender with a length: "+c);
        }
        end();
        s=open();
        try {
            put(s,("POST /api/localsend/v2/register HTTP/1.1\r\n"+TE+"\r\n").getBytes());
            put(s,body(new byte[70000],0x8000));
        } catch(IOException e) {}
        c=code(s);
        check(c!=200,"too large for register: "+c);
        s=open();
        byte[] me=a.identity().toString().getBytes();
        put(s,("POST /api/localsend/v2/register HTTP/1.1\r\n"+TE+"\r\n").getBytes());
        put(s,body(me,50));
        c=code(s);
        check(c==200,"register chunked: "+c);
        // Arcus's own pieces stay one file after another
        JSONObject jf=new JSONObject();
        for(String k:new String[]{"f0","f1"})jf.put(k,new JSONObject().put("id",k).put("fileName",k+".bin").put("size",Link.CHUNK+5L));
        a.ui.asked.clear();
        Socket ps=LinkTest.raw(a,"prepare-upload",new JSONObject().put("info",new JSONObject().put("alias","Old Arcus").put("fingerprint","old")).put("files",jf).put("arcusChunked",true).toString());
        o=a.ui.asked.poll(3,TimeUnit.SECONDS);
        a.answer(o,true);
        check(code(ps)==200,"old Arcus accepted");
        byte[] piece=new byte[Link.CHUNK];
        r.nextBytes(piece);
        int[] codes=new int[6];
        String q0=h2(o,"f0"),q1=h2(o,"f1");
        codes[0]=piece(q0,0,piece);
        codes[1]=piece(q1,0,piece);
        codes[2]=piece(q0,7,new byte[5]);
        codes[3]=piece(q0,Link.CHUNK,new byte[5]);
        codes[4]=piece(q1,0,piece);
        codes[5]=piece(q1,Link.CHUNK,new byte[5]);
        check(Arrays.equals(codes,new int[]{200,409,400,200,200,200})&&got("f0.bin").length==Link.CHUNK+5&&got("f1.bin").length==Link.CHUNK+5&&clean(),"Arcus pieces, in order: "+Arrays.toString(codes));
        a.autoSaving.add(new File("x"));
        check(a.transferring(),"saving counts as transferring");
        a.autoSaving.clear();
        System.exit(LinkTest.done());
    }
    static String h2(Link.Offer o,String k)throws Exception {
        return "upload?sessionId="+o.session+"&fileId="+k+"&token="+o.tokens.getString(k);
    }
    static int piece(String q,long at,byte[] d)throws Exception {
        Socket s=open();
        try {
            put(s,("POST /api/localsend/v2/"+q+"&arcusOffset="+at+" HTTP/1.1\r\nContent-Length: "+d.length+"\r\n\r\n").getBytes());
            put(s,d);
        } catch(IOException e) {}
        return code(s);
    }
}
