package app.arcus.transfer;

import java.io.*;
import java.util.*;

/** The parser of chunked request bodies, with random ones. */
public class ChunkedTest {
    public static void main(String[] z)throws Exception {
        Random r=new Random(5);
        for(int k=0;k<3000;k++) {
            byte[] d=new byte[r.nextInt(4000)];
            r.nextBytes(d);
            ByteArrayOutputStream b=new ByteArrayOutputStream();
            for(int i=0;i<d.length;) {
                int n=Math.min(d.length-i,1+r.nextInt(900));
                String h=Integer.toHexString(n);
                if(r.nextBoolean())h=h.toUpperCase();
                if(r.nextInt(4)==0)h="000"+h+";a=\"b\"";
                b.write((h+"\r\n").getBytes());
                b.write(d,i,n);
                b.write("\r\n".getBytes());
                i+=n;
            }
            b.write(("0\r\n"+(r.nextInt(3)==0?"X: y\r\nZ: 1\r\n":"")+"\r\nREST").getBytes());
            byte[] all=b.toByteArray();
            InputStream slow=new FilterInputStream(new ByteArrayInputStream(all)) {
                public int read(byte[] x,int o,int l)throws IOException { return super.read(x,o,Math.min(l,1+r.nextInt(50))); }
            };
            Chunked c=new Chunked(slow);
            byte[] got=c.readAllBytes();
            if(!Arrays.equals(got,d)||c.read()!=-1||!new String(slow.readAllBytes()).equals("REST"))throw new Exception("differs "+k);
            // cut anywhere: always an error, never a shorter body
            int cut=r.nextInt(all.length-4);
            try {
                new Chunked(new ByteArrayInputStream(all,0,cut)).readAllBytes();
                throw new Exception("cut accepted "+cut+"/"+all.length);
            } catch(IOException ok) {}
        }
        LinkTest.check(true,"3000 random bodies decode exactly, stop at their end, and are refused when cut");
        System.exit(LinkTest.done());
    }
}
