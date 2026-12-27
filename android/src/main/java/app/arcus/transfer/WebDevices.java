package app.arcus.transfer;

import android.app.AlertDialog;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.os.Build;
import android.text.InputType;
import android.widget.*;
import org.json.*;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.*;
import android.net.Uri;
import android.provider.OpenableColumns;

/** Web device credentials stay in app preferences; chat rows are private to the application. */
final class WebDevices {
    static final String SERVICE = "https://arcus-transfer.arcus-lqme.workers.dev";
    private final Link link;
    private final Context context;
    /** The visible activity, if any; polling and notifications also run without one during background reception. */
    volatile Home home;
    private final android.os.Handler main = new android.os.Handler(android.os.Looper.getMainLooper());
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private final SQLiteDatabase db;
    private JSONArray peers = new JSONArray();
    private boolean running, polling;
    /** Failed polls in a row: retried after 5, 10, 20… s, never later than the normal interval. */
    private int failures;
    /**
     * Every request counts against the free service limits: ask every 3 s only for 2 minutes after web activity
     * (pairing, sending, receiving), every 30 s while web devices are paired, and every 10 minutes when there are none.
     */
    private volatile long activeUntil;
    private void active(){
        boolean idle=System.currentTimeMillis()>=activeUntil;
        activeUntil=System.currentTimeMillis()+120000;
        if(idle&&running&&!polling)main.post(()->{main.removeCallbacks(tick);main.postDelayed(tick,3000);});
    }
    private long delay(){
        if(System.currentTimeMillis()<activeUntil)return 3000;
        return peers.length()>0?30000:600000;
    }
    private final ExecutorService fetch = Executors.newCachedThreadPool();
    WebDevices(Link link) {
        this.link = link;
        this.context = link.context;
        db = context.openOrCreateDatabase("web-chat", 0, null);
        db.execSQL("CREATE TABLE IF NOT EXISTS messages(seq INTEGER PRIMARY KEY,peer TEXT,body TEXT,file TEXT,outgoing INTEGER)");
        // When each message was sent and how large its file is; older rows do not have them. Added one by one, so a
        // failure in between is completed the next time.
        Set<String> columns=new HashSet<>();
        try(Cursor c=db.rawQuery("PRAGMA table_info(messages)",null)){while(c.moveToNext())columns.add(c.getString(1));}
        for(String column:new String[]{"date","size"})if(!columns.contains(column))db.execSQL("ALTER TABLE messages ADD COLUMN "+column+" INTEGER");
        // The last list, so paired browsers show at once after a restart (grey until the service confirms them).
        try{JSONArray saved=new JSONArray(link.prefs.getString("webPeers","[]"));for(int i=0;i<saved.length();i++)saved.getJSONObject(i).put("online",false);peers=saved;}catch(Exception ignored){}
    }
    /** Files are limited to 32 MiB by the service. */
    private static final long FILE_LIMIT=32L*1024*1024;
    private JSONObject request(String operation, JSONObject payload, String token) throws Exception {
        EdgeFallback.Reply reply=exchange(operation,payload.toString().getBytes(StandardCharsets.UTF_8),token);
        try{return new JSONObject(reply.text());}catch(JSONException e){return new JSONObject();}
    }
    /** One request to the service; an error (with a message for the user) unless it answers 200. */
    private EdgeFallback.Reply exchange(String operation, byte[] body, String token) throws Exception {
        URL url=new URL(SERVICE + "/api/" + operation);
        // Same limits as the desktop app: 20 s for an answer, 2 minutes for a file going up or coming down.
        int timeout=operation.equals("send")||operation.equals("file-json")?120000:20000;
        EdgeFallback.Reply reply=null;
        String edge=EdgeFallback.edge;
        if(edge!=null){try{reply=EdgeFallback.post(edge,url,token,body,timeout);}catch(IOException e){EdgeFallback.edge=null;}}
        if(reply==null){
            try{reply=direct(url,token,body,timeout);}
            catch(UnknownHostException e){throw new IOException(networkText(e));}
            catch(IOException e){
                reply=EdgeFallback.retry(url,token,body,timeout);
                if(reply==null)throw new IOException(networkText(e));
            }
        }
        if(reply.status==401){
            if(!explained(reply))throw new IOException(statusText(0,operation));
            if(!token.isEmpty()&&token.equals(token()))unregistered();
        }
        if(reply.status!=200)throw new IOException(statusText(reply.status,operation));
        return reply;
    }
    /**
     * The service no longer knows this device (it forgets apps not used for 30 days): the Web button starts again from the
     * beginning, as on the other apps, instead of repeating "register it again" with no way to do it.
     */
    private void unregistered(){
        link.prefs.edit().remove("webSecret").remove("webPeers").apply();
        main.post(()->{peers=new JSONArray();Home h=home;if(h!=null)h.refresh();});
    }
    /** The service explains its refusals in JSON; a 401 without that is from a proxy or a sign-in page on the way. */
    private static boolean explained(EdgeFallback.Reply reply){
        try{return !new JSONObject(reply.text()).optString("error").isEmpty();}catch(JSONException e){return false;}
    }
    /** A byte buffer whose contents can be used without copying them (a file as base64 can be 43 MB). */
    private static final class Bytes extends ByteArrayOutputStream {
        Bytes(int size){super(size);}
        byte[] array(){return buf;}
    }
    private static EdgeFallback.Reply direct(URL url,String token,byte[] body,int timeout)throws IOException{
        HttpURLConnection conn=(HttpURLConnection)url.openConnection();
        try {
            conn.setInstanceFollowRedirects(false);
            conn.setRequestMethod("POST"); conn.setConnectTimeout(6000); conn.setReadTimeout(timeout);
            conn.setRequestProperty("Content-Type","application/json");
            conn.setRequestProperty("Authorization","Bearer " + token); conn.setDoOutput(true);
            // A file (up to 43 MB as base64) is streamed as is instead of being copied into another buffer first; small
            // requests stay buffered, so the connection can still retry them by itself on a stale pooled connection.
            if(body.length>1<<20)conn.setFixedLengthStreamingMode(body.length);
            try(OutputStream out=conn.getOutputStream()) {out.write(body);}
            int status=conn.getResponseCode();
            int expected=conn.getContentLength();
            Bytes bytes=new Bytes(expected>0?Math.min(expected,48<<20):8192);
            try(InputStream in=status==200?conn.getInputStream():conn.getErrorStream()) {
                if(in!=null){byte[] buffer=new byte[65536];for(int n;(n=in.read(buffer))>0;)bytes.write(buffer,0,n);}
            }
            return new EdgeFallback.Reply(status,bytes.array(),bytes.size());
        }finally{conn.disconnect();}
    }
    /** Why the service could not be reached, in the app's language (same wording as the other apps). */
    private String networkText(IOException e){
        if(e instanceof javax.net.ssl.SSLException)return link.tr("Could not connect securely to the Arcus service: the certificate is not trusted. This network may be intercepting traffic.","No se pudo conectar de forma segura al servicio Arcus: el certificado no es de confianza. Esta red puede estar interceptando el tráfico.","无法安全连接到 Arcus 服务：收到的证书不受信任。网络可能被拦截（代理、抓包或安全软件）。");
        if(e instanceof UnknownHostException)return link.tr("The Arcus service could not be found. Check the network or DNS.","No se encuentra el servicio Arcus. Revisa la red o el DNS.","找不到 Arcus 服务，请检查网络或 DNS。");
        if(e instanceof SocketTimeoutException)return link.tr("The Arcus service took too long to answer. Try again later.","El servicio Arcus tardó demasiado en responder. Inténtalo más tarde.","连接 Arcus 服务超时，请稍后重试。");
        return link.tr("Could not connect to the Arcus service. Check the network.","No se pudo conectar al servicio Arcus. Revisa la red.","无法连接 Arcus 服务，请检查网络。");
    }
    private String statusText(int status,String operation){
        switch(status){
            case 401:return link.tr("This device is no longer registered. Register it again.","Este dispositivo ya no está registrado. Vuelve a registrarlo.","这台设备已解除注册，请重新注册。");
            case 400:case 403:if(operation.equals("scan")||operation.equals("connect"))return link.tr("This QR code is no longer valid. Get a new one in the browser.","Este código QR ya no sirve. Pide otro en el navegador.","二维码已失效，请在网页上换一个。");
                return operation.equals("enroll")?link.tr("The code is wrong or has expired; get a new one on the other device.","El código es incorrecto o ha caducado; pide otro en el otro dispositivo.","配对码不正确或已过期，请在另一台设备上换一个码。")
                :link.tr("The Arcus service refused the request.","El servicio Arcus rechazó la solicitud.","Arcus 服务拒绝了请求。");
            case 404:if(operation.equals("file-json"))return link.tr("This attachment is no longer on the server; it keeps them for 7 days.","Este adjunto ya no está en el servidor; los guarda 7 días.","附件不存在或已过期（服务器只保留 7 天）。");
                return link.tr("That web device has been removed.","Ese dispositivo web se ha eliminado.","该网页设备已被移除。");
            case 409:return link.tr("This device identity is already registered.","Esta identidad de dispositivo ya está registrada.","设备身份冲突，已被注册。");
            case 413:return link.tr("Attachment too large: 32 MB per file and 256 MB per device every 7 days.","Adjunto demasiado grande: 32 MB por archivo y 256 MB por dispositivo cada 7 días.","附件太大：单个文件限 32 MB，每台设备 7 天内最多发送 256 MB。");
            case 507:return link.tr("The server storage is full. Try again later.","El almacenamiento del servidor está lleno. Inténtalo más tarde.","服务器存储空间已满，请稍后再试。");
            case 429:return link.tr("Too many attempts. Try again in 5 minutes.","Demasiados intentos. Vuelve a intentarlo en 5 minutos.","尝试过多，请在 5 分钟后重试。");
            default:return link.tr("The Arcus service is not available right now. Try again later.","El servicio Arcus no está disponible ahora. Inténtalo más tarde.","Arcus 服务暂时不可用，请稍后重试。");
        }
    }
    /** Shows this device's new name on the web devices too (same as the Mac and desktop apps). */
    void renameSelf(String name){
        if(token().isEmpty())return;
        io.execute(()->{try{api("rename",new JSONObject().put("name",name));}catch(Exception ignored){}});
    }
    private String token(){return link.prefs.getString("webSecret","");}
    /** Phone or tablet, for this device's icon on the web devices (same rule as the local network announcement). */
    private String type(){return context.getResources().getConfiguration().smallestScreenWidthDp>=600?"tablet":"phone";}
    private JSONObject api(String op,JSONObject b)throws Exception{return request(op,b,token());}
    interface Work {void run()throws Exception;}
    private void submit(Work work){
        waiting.incrementAndGet();
        io.execute(()->{try{work.run();}catch(Exception e){error(e);}finally{waiting.decrementAndGet();}});
    }
    private void error(Exception e){
        String message=e.getMessage()!=null?e.getMessage():statusText(0,"");
        main.post(()->{Home h=home;if(h!=null&&!h.isDestroyed())h.toast(message);});
    }
    /** Something the user asked for is still on its way to or from the service. */
    private final java.util.concurrent.atomic.AtomicInteger waiting=new java.util.concurrent.atomic.AtomicInteger();
    boolean working(){return waiting.get()>0;}
    /** The list right after a change; when only this fails the change itself did succeed, and the next poll shows it. */
    private void sync(){try{poll();}catch(Exception ignored){}}
    /** What the screen shows of the web devices. "seen" changes with every poll: redrawing for it interrupted typing. */
    static String shown(JSONArray list){
        StringBuilder b=new StringBuilder();
        for(int i=0;i<list.length();i++){JSONObject p=list.optJSONObject(i);if(p!=null)b.append(p.optString("id")).append('\n').append(p.optString("name")).append('\n').append(p.optBoolean("online")).append('\n');}
        return b.toString();
    }
    void pair(){
        if(!token().isEmpty()){issue();return;}
        EditText key=new EditText(home);
        key.setHint(link.tr("Code from another of your devices (optional)","Código de otro de tus dispositivos (opcional)","另一台设备的 8 位配对码（可选）"));
        key.setInputType(InputType.TYPE_CLASS_NUMBER);
        key.setFilters(new android.text.InputFilter[]{new android.text.InputFilter.LengthFilter(8)});
        // Without a code this device starts its own group; with a code from another device it joins that one.
        new AlertDialog.Builder(home).setTitle(link.tr("Web devices","Dispositivos web","网页设备"))
            .setMessage(link.tr("Pair any browser with this device to exchange messages and files (32 MB per file, kept on the server for 7 days). Just press Start. If you already use the web feature on another device, enter the code it shows so both share the same web devices.",
                "Vincula cualquier navegador con este dispositivo para enviaros mensajes y archivos (32 MB por archivo; el servidor los guarda 7 días). Pulsa «Empezar». Si ya usas la web en otro dispositivo, introduce el código que muestra para compartir los mismos dispositivos web.",
                "把任何浏览器和这台设备配对，就能互发消息和文件（单个文件 32 MB，服务器保留 7 天）。直接点「开始」即可。如果你已在另一台设备上用过远程，可以输入那台设备显示的 8 位配对码，两台设备就会共用同一组网页设备。"))
            .setView(key).setNegativeButton(android.R.string.cancel,null)
            .setPositiveButton(link.tr("Start","Empezar","开始"),(dialog,index)->{
                String ticket=key.getText().toString().replaceAll("\\s","");
                connecting();
                submit(()->{enroll(ticket);showCode();});
            }).show();
    }
    private void enroll(String ticket)throws Exception{
        String secret=link.prefs.getString("webRegistrationSecret","");
        if(secret.isEmpty()){
            byte[] bytes=new byte[32];new SecureRandom().nextBytes(bytes);
            StringBuilder hex=new StringBuilder();
            for(byte b:bytes)hex.append(String.format(java.util.Locale.ROOT,"%02x",b&255));
            secret=hex.toString();
            link.prefs.edit().putString("webRegistrationSecret",secret).commit();
        }
        request("enroll",new JSONObject().put("id",link.fingerprint).put("name",link.prefs.getString("alias",Build.MODEL)).put("type",type()).put("secret",secret),ticket);
        link.prefs.edit().putString("webSecret",secret).remove("webRegistrationSecret").commit();
        active();
    }
    private static final java.util.regex.Pattern SCANNED=java.util.regex.Pattern.compile(java.util.regex.Pattern.quote(SERVICE)+"/link/?#([A-Za-z0-9_-]{22})");
    /** The link in the address of the QR code that Arcus Web shows, or null if it is any other address. */
    static String linkIn(String address){
        java.util.regex.Matcher m=SCANNED.matcher(address==null?"":address);
        return m.matches()?m.group(1):null;
    }
    /** The browser chose this name itself: one short line, so it cannot pass for a text of Arcus in the question. */
    static String browser(String name){
        String clean=name.replaceAll("[\\p{C}\\p{Z}]+"," ").trim();
        if(clean.codePointCount(0,clean.length())>40)clean=clean.substring(0,clean.offsetByCodePoints(0,40)).trim()+"…";
        return clean.isEmpty()?"Web":clean;
    }
    private AlertDialog asking;
    /**
     * The phone's camera opened the QR code of a browser that wants to connect. Anybody can show such a code, and the
     * browser gets to write to this person's devices: nothing happens until they agree.
     */
    void scanned(String address){
        String code=linkIn(address);
        if(code==null){error(new IOException(statusText(400,"scan")));return;}
        // Only when the answer takes a while, and gone when the question comes: it would cover its text.
        Toast wait=Toast.makeText(context,connectingText(),Toast.LENGTH_LONG);Runnable slow=wait::show;
        main.postDelayed(slow,1200);
        submit(()->{
            String name;
            try{name=browser(request("scan",new JSONObject().put("link",code),"").optString("name"));}
            finally{main.removeCallbacks(slow);main.post(wait::cancel);}
            main.post(()->{
                Home h=home;if(h==null||h.isDestroyed())return;
                if(asking!=null)asking.dismiss();
                asking=new AlertDialog.Builder(h).setTitle(link.tr("Connect this browser?","¿Conectar este navegador?","要连接这个浏览器吗？"))
                    .setMessage(name+"\n\n"+link.tr("It will be able to exchange messages and files with your devices (32 MB per file, kept on the server for 7 days). Only connect it if you opened that page yourself.",
                        "Podrá intercambiar mensajes y archivos con tus dispositivos (32 MB por archivo; el servidor los guarda 7 días). Conéctalo solo si esa página la has abierto tú.",
                        "连接后，它可以和你的设备互发消息和文件（单个文件 32 MB，服务器保留 7 天）。只有这个网页是你自己打开的，才点「连接」。"))
                    .setNegativeButton(link.tr("Cancel","Cancelar","取消"),(d,i)->answer(code,false))
                    .setPositiveButton(link.tr("Connect","Conectar","连接"),(d,i)->answer(code,true))
                    .setOnCancelListener(d->answer(code,false)).create();
                asking.setCanceledOnTouchOutside(false);asking.show();
            });
        });
    }
    private void answer(String code,boolean accept){
        if(!accept){
            // The page says so at once. A device that never used the web feature has no way to answer: the code just expires.
            if(!token().isEmpty())io.execute(()->{try{api("connect",new JSONObject().put("link",code).put("accept",false));}catch(Exception ignored){}});
            return;
        }
        connecting();
        submit(()->{
            if(token().isEmpty())enroll("");
            api("connect",new JSONObject().put("link",code).put("accept",true));
            active();sync();
            main.post(()->{Home h=home;if(h!=null&&!h.isDestroyed()){h.refresh();h.toast(link.tr("Browser connected","Navegador conectado","浏览器已连接"));}});
        });
    }
    private void issue(){connecting();submit(this::showCode);}
    /** Where the service is slow or blocked the answer can take up to half a minute: say that something is happening. */
    private void connecting(){
        Home h=home;if(h!=null&&!h.isDestroyed())h.toast(connectingText());
    }
    private String connectingText(){return link.tr("Connecting to the Arcus service…","Conectando con el servicio Arcus…","正在连接 Arcus 服务…");}
    private void showCode()throws Exception{
        active();
        String code=api("code",new JSONObject()).optString("code");
        if(!code.matches("\\d{8}"))throw new IOException(statusText(0,"code"));
        main.post(()->{Home home=this.home;if(home!=null&&!home.isDestroyed())new AlertDialog.Builder(home).setTitle(link.tr("Web devices","Dispositivos web","网页设备")).setView(qrView(home,SERVICE+"/#pair="+code)).setMessage(link.tr("Scan the QR code with your phone to pair it at once, or open Arcus Web in a browser and enter this code (another of your devices can also join with it):","Escanea el código QR con el móvil para vincularlo al instante, o abre Arcus Web en un navegador e introduce este código (otro de tus dispositivos también puede unirse con él):","用手机扫二维码就能直接配对；也可以在浏览器打开 Arcus 网页版，输入配对码（你的另一台设备也可以用这个码加入）：")+"\n"+SERVICE+"\n\n"+code.substring(0,4)+" "+code.substring(4)+"\n\n"+link.tr("To connect a computer's browser you can also press the scan button in Arcus and point the camera at the QR code of that page.","Para conectar el navegador de un ordenador también puedes pulsar el botón de escanear de Arcus y apuntar al código QR de esa página.","要连接电脑上的浏览器，也可以点 Arcus 主界面的「扫一扫」，对准网页上的二维码。")+"\n\n"+link.tr("Valid for 5 minutes, single use.","Válido 5 minutos, un solo uso.","5 分钟内有效，仅可使用一次。")).setNeutralButton(link.tr("New code","Otro código","换一个码"),(dialog,index)->issue()).setPositiveButton(android.R.string.ok,null).show();});
    }
    /** The QR code opens Arcus Web as …/#pair=<code>, which pairs the browser by itself. Always black on white. */
    private static android.view.View qrView(Context context,String text){
        boolean[][] m=Qr.encode(text);
        LinearLayout box=new LinearLayout(context);box.setGravity(android.view.Gravity.CENTER);
        if(m==null)return box;
        int quiet=4,cells=m.length+2*quiet,density=Math.round(context.getResources().getDisplayMetrics().density);
        int scale=Math.max(2,Math.round(200f*density/cells)),size=cells*scale;
        int[] pixels=new int[size*size];
        for(int y=0;y<size;y++)for(int x=0;x<size;x++){int mx=x/scale-quiet,my=y/scale-quiet;
            pixels[y*size+x]=mx>=0&&my>=0&&mx<m.length&&my<m.length&&m[my][mx]?0xff000000:0xffffffff;}
        ImageView image=new ImageView(context);
        image.setImageBitmap(android.graphics.Bitmap.createBitmap(pixels,size,size,android.graphics.Bitmap.Config.ARGB_8888));
        image.setImportantForAccessibility(android.view.View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        // Phones that darken light apps by themselves (force dark) would otherwise invert the code to white on black,
        // which some scanners do not read.
        image.setForceDarkAllowed(false);box.setForceDarkAllowed(false);
        int pad=Math.round(12*context.getResources().getDisplayMetrics().density);
        box.setPadding(pad,pad,pad,0);box.addView(image,new LinearLayout.LayoutParams(size,size));
        return box;
    }
    private final Runnable tick=new Runnable(){public void run(){
        if(!running)return;
        if(token().isEmpty()){main.postDelayed(this,3000);return;}
        if(polling)return; // one poll at a time, even if start() is called again
        polling=true;
        io.execute(()->{
            // Some phones cut background network silently; bound each poll so the loop always continues.
            java.util.concurrent.Future<?> f=fetch.submit(()->{poll();return null;});
            boolean failed=false;
            try{f.get(25,java.util.concurrent.TimeUnit.SECONDS);failures=0;}
            catch(Exception e){f.cancel(true);failed=true;failures++;android.util.Log.w("ArcusWeb","sync failed: "+e);}
            // A short failure is retried soon; while the service stays unreachable (for example where workers.dev is
            // blocked) the retries slow down to the normal interval instead of asking every minute all day.
            long wait=failed?Math.min(delay(),5000L<<Math.min(failures-1,7)):delay();
            main.post(()->{polling=false;if(running){main.removeCallbacks(this);main.postDelayed(this,wait);}});
        });
    }};
    void start(){running=true;main.removeCallbacks(tick);main.post(tick);}
    void stop(){running=false;main.removeCallbacks(tick);}
    private void poll()throws Exception{
        // The cursor is kept apart from the rows: clearing or deleting a conversation must not fetch it again.
        long after=Math.max(link.prefs.getLong("webCursor",0),android.database.DatabaseUtils.longForQuery(db,"SELECT coalesce(max(seq),0) FROM messages",null));
        JSONObject state=api("state",new JSONObject().put("after",after).put("type",type()));
        JSONArray next=state.getJSONArray("peers"), rows=state.getJSONArray("messages");
        db.beginTransaction();
        try{
            for(int i=0;i<rows.length();i++){
                JSONObject m=rows.getJSONObject(i);
                boolean sent=m.getString("sender").equals(link.fingerprint);
                // It did arrive: the same words again are another message.
                Unsent last=unsent;if(sent&&last!=null&&last.id.equals(m.optString("id"))){
                    unsent=null;
                    main.post(()->{Home h=home;if(h!=null)h.arrived(last.peer,last.text);});
                }
                ContentValues values=new ContentValues();
                values.put("seq",m.getLong("seq"));values.put("peer",m.getString(sent?"recipient":"sender"));
                values.put("outgoing",sent?1:0);values.put("body",m.getString("body"));
                values.put("date",m.optLong("date"));values.put("size",m.optLong("size"));
                if(!m.isNull("file"))values.put("file",m.getString("file"));
                boolean inserted=db.insertWithOnConflict("messages",null,values,SQLiteDatabase.CONFLICT_IGNORE)!=-1;
                if(inserted&&!sent){link.markUnread(m.getString("sender"));active();}
                if(inserted&&!sent&&link.ui==null){
                    String from=m.getString("sender"),who=from;
                    for(int k=0;k<next.length();k++){JSONObject p=next.optJSONObject(k);if(from.equals(p.optString("id")))who=p.optString("name",from);}
                    Notify.message(context,link,from,who,m.isNull("file")?m.getString("body"):m.getString("file"));
                }
            }
            db.setTransactionSuccessful();
        }finally{db.endTransaction();}
        long last=after;for(int i=0;i<rows.length();i++)last=Math.max(last,rows.getJSONObject(i).getLong("seq"));
        if(last!=link.prefs.getLong("webCursor",0))link.prefs.edit().putLong("webCursor",last).apply();
        main.post(()->{
            if(!running)return;
            boolean changed=!shown(peers).equals(shown(next));
            peers=next;
            if(changed)link.prefs.edit().putString("webPeers",next.toString()).apply();
            Home h=home;if(h!=null&&(changed||rows.length()>0))h.refresh();
        });
    }
    /** Asks twice, then removes the web device from the service and its chat rows from this phone. */
    /** Deletes this phone's copy of a web conversation; the browser stays paired. */
    void clear(String id){
        io.execute(()->{db.delete("messages","peer=?",new String[]{id});link.markRead(id);main.post(()->{Home h=home;if(h!=null&&!h.isDestroyed())h.draw();});});
    }
    void confirmDelete(String id,String name,Runnable after){
        String delete=link.tr("Delete device","Eliminar dispositivo","删除设备");
        new AlertDialog.Builder(home).setTitle(link.tr("Delete this device?","¿Eliminar este dispositivo?","删除这台设备？"))
            .setMessage(name+"\n\n"+link.tr(
                "This web device is removed from Arcus on every Mac and phone, together with its messages and files on the Arcus service. The conversation on this phone is deleted too. The browser must pair again to return.",
                "Este dispositivo web se quitará de Arcus en todos los Mac y teléfonos, junto con sus mensajes y archivos en el servicio de Arcus. También se borrará la conversación de este teléfono. El navegador tendrá que vincularse de nuevo para volver.",
                "这个网页设备会从所有 Mac 和手机的 Arcus 中移除，Arcus 服务器上它的消息和附件也会一并删除。本机上与它的聊天记录同样会删除。该浏览器需要重新配对才能再次使用。"))
            .setNegativeButton(android.R.string.cancel,null)
            .setPositiveButton(delete,(first,a)->new AlertDialog.Builder(home)
                .setTitle(link.tr("Delete permanently?","¿Eliminar definitivamente?","确定永久删除？"))
                .setMessage(link.tr("This can't be undone.","Esta acción no se puede deshacer.","此操作无法撤销。"))
                .setNegativeButton(android.R.string.cancel,null)
                .setPositiveButton(delete,(second,b)->submit(()->{
                    api("remove",new JSONObject().put("peer",id));
                    db.delete("messages","peer=?",new String[]{id});
                    // Drop it from the list at once; the next poll may wait behind a slow request (B23).
                    main.post(()->{JSONArray left=new JSONArray();
                        for(int i=0;i<peers.length();i++){JSONObject p=peers.optJSONObject(i);if(p!=null&&!id.equals(p.optString("id")))left.put(p);}
                        peers=left;link.prefs.edit().putString("webPeers",left.toString()).apply();after.run();});
                    sync();
                })).show())
            .show();
    }
    void rename(String id,String name){
        EditText input=new EditText(home);input.setSingleLine();input.setText(name);input.setSelection(name.length());
        input.setFilters(new android.text.InputFilter[]{new android.text.InputFilter.LengthFilter(64)});
        new AlertDialog.Builder(home).setTitle(link.tr("Rename","Cambiar nombre","改名")).setView(input)
            .setNegativeButton(android.R.string.cancel,null)
            .setPositiveButton(link.tr("Save","Guardar","保存"),(dialog,index)->{
                String value=input.getText().toString().trim();
                if(value.isEmpty()){home.toast(link.tr("Enter a name","Escribe un nombre","请输入名称"));return;}
                submit(()->{api("rename",new JSONObject().put("peer",id).put("name",value));sync();});
            }).show();
    }
    boolean isEmpty(){return peers.length()==0;}
    List<String[]> list(){
        List<String[]> out=new ArrayList<>();
        for(int i=0;i<peers.length();i++){JSONObject p=peers.optJSONObject(i);out.add(new String[]{p.optString("id"),p.optString("name")});}
        return out;
    }
    /** Whether that browser is open right now (the service saw it in the last 75 s). Messages reach it either way. */
    boolean online(String id){
        for(int i=0;i<peers.length();i++){JSONObject p=peers.optJSONObject(i);if(p!=null&&id.equals(p.optString("id")))return p.optBoolean("online");}
        return false;
    }
    String name(String id){for(String[] p:list())if(p[0].equals(id))return p[1];return null;}
    /** Conversation rows with a web device, in the same shape as local chats. */
    List<Chats.Msg> messages(String peer){
        List<Chats.Msg> out=new ArrayList<>();
        try(Cursor c=db.rawQuery("SELECT seq,outgoing,body,file,date,size FROM messages WHERE peer=? ORDER BY seq",new String[]{peer})){
            while(c.moveToNext()){
                Chats.Msg m=new Chats.Msg();m.id=String.valueOf(c.getLong(0));m.peer=peer;m.out=c.getInt(1)==1;
                m.body=c.isNull(3)?c.getString(2):c.getString(3);m.kind=c.isNull(3)?"text":Chats.kind(m.body);m.date=c.getLong(4);m.size=c.isNull(3)?0:c.getLong(5);out.add(m);
            }
        }
        return out;
    }
    void sendText(String peer,String text){
        active();
        submit(()->{
            // Sent again after an answer that never came, a message keeps its id: the service then stores it only once.
            Unsent message=Unsent.next(unsent,peer,text);unsent=message;
            try{api("send",new JSONObject().put("to",peer).put("id",message.id).put("body",text));}
            catch(Exception e){main.post(()->{Home h=home;if(h!=null)h.unsent(peer,text);});throw e;}
            unsent=null;
            sync();
        });
    }
    private volatile Unsent unsent;
    void sendFiles(String peer,List<Uri> uris){
        active();
        link.keepAccess(uris,true);
        submit(()->{try{
            String tooLarge=link.tr("Web files are limited to 32 MiB","Los archivos web tienen un límite de 32 MiB","网页设备单个文件限 32 MiB");
            boolean skipped=false;
            for(Uri uri:uris){
                String name;long size;
                try(Cursor c=context.getContentResolver().query(uri,new String[]{OpenableColumns.DISPLAY_NAME,OpenableColumns.SIZE},null,null,null)){
                    if(c==null||!c.moveToFirst())throw new FileNotFoundException();name=c.getString(0);size=c.isNull(1)?-1:c.getLong(1);
                }
                // The service refuses names with a slash, invisible characters or more than 220 bytes.
                name=fileName(name==null?null:name.replaceAll("\\p{Cf}",""));
                if(size>FILE_LIMIT){skipped=true;continue;} // the other files still go
                try(InputStream in=context.getContentResolver().openInputStream(uri)){
                    if(in==null)throw new FileNotFoundException();
                    byte[] body;
                    try{body=sendBody(peer,Link.id(),name,in,size);}
                    catch(OutOfMemoryError e){throw new IOException(link.tr("Not enough memory to send this file.","No hay memoria suficiente para enviar este archivo.","内存不足，无法发送这个文件。"));}
                    if(body==null){skipped=true;continue;}
                    exchange("send",body,token());
                }
            }
            sync();
            if(skipped)throw new IOException(tooLarge);
        }catch(FileNotFoundException|SecurityException e){throw new IOException(link.tr("The file can't be read.","No se puede leer el archivo.","无法读取文件。"));
        }finally{link.keepAccess(uris,false);}});
    }
    /** Downloads an attachment into the cache and lets the user pick where to keep it. */
    void save(String seq,String name){
        if(!saving.add(seq))return; // already on its way
        Home shown=home;if(shown!=null)shown.toast(link.tr("Downloading…","Descargando…","正在下载…"));
        submit(()->{try{
            EdgeFallback.Reply reply=exchange("file-json",new JSONObject().put("seq",Long.parseLong(seq)).toString().getBytes(StandardCharsets.UTF_8),token());
            // The name comes from the other device: only its last part is used, so it cannot point outside this folder.
            File dir=new File(new File(context.getCacheDir(),"web"),seq);Chats.delete(dir);dir.mkdirs();
            File out=new File(dir,fileName(name));
            try(FileOutputStream f=new FileOutputStream(out)){writeData(reply,f);}
            catch(Exception e){out.delete();throw e;}
            main.post(()->{saved.add(out);offerSaved();});
        }finally{saving.remove(seq);}});
    }
    private final Set<String> saving=java.util.concurrent.ConcurrentHashMap.newKeySet();
    /** Downloaded attachments still to be put where the user wants, one by one; Android opens the picker only from the screen. */
    private final ArrayDeque<File> saved=new ArrayDeque<>();
    void offerSaved(){
        Home h=home;if(h==null||h.isDestroyed()||link.ui!=h||h.exporting!=null||saved.isEmpty())return;
        h.exportFile(saved.poll(),false);
    }

    /**
     * A file name that is safe to create: the last part of name, control characters replaced, shortened (keeping the
     * extension) to fit, or "file" when nothing usable is left.
     */
    static String fileName(String name){
        String n=name==null?"":name;
        n=n.substring(Math.max(n.lastIndexOf('/'),n.lastIndexOf('\\'))+1).replaceAll("[\\x00-\\x1f\\x7f-\\x9f]","_").replaceAll("[\\u202a-\\u202e\\u2066-\\u2069]","").trim();
        if(n.isEmpty()||n.equals(".")||n.equals(".."))return "file";
        int dot=n.lastIndexOf('.');String ext=dot>0&&n.length()-dot<=16?n.substring(dot):"",base=n.substring(0,n.length()-ext.length());
        while(!base.isEmpty()&&(base+ext).getBytes(StandardCharsets.UTF_8).length>200)base=base.substring(0,base.offsetByCodePoints(base.length(),-1));
        n=base.isEmpty()?"file"+ext:base+ext;
        return Link.validName(n)?n:"file";
    }

    /**
     * The JSON body of a "send" with a file, {"to","id","body","file","data"}, built straight into one array: the
     * file is read once and its base64 written in place, instead of keeping the file, its base64 text and the JSON
     * text in memory at the same time (several hundred MB for a 32 MB file). size is -1 when unknown. Returns null
     * when the file is larger than the service accepts.
     */
    static byte[] sendBody(String to,String id,String name,InputStream in,long size)throws IOException{
        byte[] raw=null;
        if(size<0){ // unknown size: read it first, up to the limit
            ByteArrayOutputStream all=new ByteArrayOutputStream();byte[] b=new byte[65536];
            for(int n;(n=in.read(b))>0;){all.write(b,0,n);if(all.size()>FILE_LIMIT)return null;}
            raw=all.toByteArray();size=raw.length;
        }
        if(size>FILE_LIMIT)return null;
        byte[] head=("{\"to\":"+JSONObject.quote(to)+",\"id\":"+JSONObject.quote(id)+",\"body\":\"\",\"file\":"+JSONObject.quote(name)+",\"data\":\"").getBytes(StandardCharsets.UTF_8);
        byte[] tail="\"}".getBytes(StandardCharsets.UTF_8);
        long encoded=(size+2)/3*4;
        byte[] body=new byte[(int)(head.length+encoded+tail.length)];
        System.arraycopy(head,0,body,0,head.length);
        int[] at={head.length};
        OutputStream into=new OutputStream(){
            @Override public void write(int b)throws IOException{if(at[0]>=head.length+encoded)throw new IOException("file changed");body[at[0]++]=(byte)b;}
            @Override public void write(byte[] b,int off,int len)throws IOException{if(at[0]+len>head.length+encoded)throw new IOException("file changed");System.arraycopy(b,off,body,at[0],len);at[0]+=len;}
        };
        try(OutputStream base64=java.util.Base64.getEncoder().wrap(into)){
            if(raw!=null)base64.write(raw);else Link.copy(in,base64,size);
        }
        if(at[0]!=head.length+encoded)throw new IOException("file changed");
        System.arraycopy(tail,0,body,at[0],tail.length);
        return body;
    }

    /**
     * Writes the file of a "file-json" answer, {"data":"<base64>"}, decoding the base64 straight from the answer's
     * bytes instead of turning them into text twice (JSON, then base64). Falls back to a plain JSON parse when the
     * answer does not have that simple shape.
     */
    static void writeData(EdgeFallback.Reply reply,OutputStream out)throws Exception{
        byte[] b=reply.body;int n=reply.length,start=-1,end=-1;
        byte[] key="\"data\"".getBytes(StandardCharsets.US_ASCII);
        outer:for(int i=0;i+key.length<=n;i++){
            for(int k=0;k<key.length;k++)if(b[i+k]!=key[k])continue outer;
            int j=i+key.length;while(j<n&&(b[j]==' '||b[j]==':'||b[j]=='\n'||b[j]=='\r'||b[j]=='\t'))j++;
            if(j<n&&b[j]=='"'){start=j+1;end=start;while(end<n&&base64(b[end]))end++;if(end>=n||b[end]!='"')start=-1;}
            break;
        }
        if(start<0){ // not the expected shape: let the JSON parser deal with escapes
            out.write(java.util.Base64.getMimeDecoder().decode(new JSONObject(reply.text()).getString("data")));
            return;
        }
        try(InputStream decoded=java.util.Base64.getDecoder().wrap(new ByteArrayInputStream(b,start,end-start))){
            byte[] buffer=new byte[65536];for(int k;(k=decoded.read(buffer))>0;)out.write(buffer,0,k);
        }
    }
    private static boolean base64(byte c){return c>='A'&&c<='Z'||c>='a'&&c<='z'||c>='0'&&c<='9'||c=='+'||c=='/'||c=='=';}
}
