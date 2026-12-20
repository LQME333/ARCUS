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
    private static final String SERVICE = "https://arcus-transfer.arcus-lqme.workers.dev";
    private final Link link;
    private final Context context;
    /** The visible activity, if any; polling and notifications also run without one during background reception. */
    volatile Home home;
    private final android.os.Handler main = new android.os.Handler(android.os.Looper.getMainLooper());
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private final SQLiteDatabase db;
    private JSONArray peers = new JSONArray();
    private boolean running, polling;
    /** Failed polls in a row: retried after 5, 10, 20… up to 60 s instead of waiting the full interval. */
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
        // The last list, so paired browsers show at once after a restart (grey until the service confirms them).
        try{JSONArray saved=new JSONArray(link.prefs.getString("webPeers","[]"));for(int i=0;i<saved.length();i++)saved.getJSONObject(i).put("online",false);peers=saved;}catch(Exception ignored){}
    }
    private JSONObject request(String operation, JSONObject payload, String token) throws Exception {
        URL url=new URL(SERVICE + "/api/" + operation);
        byte[] body=payload.toString().getBytes(StandardCharsets.UTF_8);
        int timeout=60000;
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
        JSONObject json;
        try{json=new JSONObject(reply.body);}catch(JSONException e){json=new JSONObject();}
        if(reply.status!=200)throw new IOException(statusText(reply.status,operation));
        return json;
    }
    private static EdgeFallback.Reply direct(URL url,String token,byte[] body,int timeout)throws IOException{
        HttpURLConnection conn=(HttpURLConnection)url.openConnection();
        try {
            conn.setInstanceFollowRedirects(false);
            conn.setRequestMethod("POST"); conn.setConnectTimeout(6000); conn.setReadTimeout(timeout);
            conn.setRequestProperty("Content-Type","application/json");
            conn.setRequestProperty("Authorization","Bearer " + token); conn.setDoOutput(true);
            try(OutputStream out=conn.getOutputStream()) {out.write(body);}
            int status=conn.getResponseCode();
            ByteArrayOutputStream bytes=new ByteArrayOutputStream();
            try(InputStream in=status==200?conn.getInputStream():conn.getErrorStream()) {
                if(in!=null){byte[] buffer=new byte[65536];for(int n;(n=in.read(buffer))>0;)bytes.write(buffer,0,n);}
            }
            return new EdgeFallback.Reply(status,bytes.toString("UTF-8"));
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
            case 400:case 403:return operation.equals("enroll")?link.tr("The code is wrong or has expired; get a new one on the other device.","El código es incorrecto o ha caducado; pide otro en el otro dispositivo.","配对码不正确或已过期，请在另一台设备上换一个码。")
                :link.tr("The Arcus service refused the request.","El servicio Arcus rechazó la solicitud.","Arcus 服务拒绝了请求。");
            case 404:return link.tr("That web device has been removed.","Ese dispositivo web se ha eliminado.","该网页设备已被移除。");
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
        io.execute(()->{try{work.run();}catch(Exception e){main.post(()->{Home h=home;if(h!=null&&!h.isDestroyed())h.toast(e.getMessage());});}});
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
                submit(()->{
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
                    showCode();
                });
            }).show();
    }
    private void issue(){submit(this::showCode);}
    private void showCode()throws Exception{
        active();
        String code=api("code",new JSONObject()).getString("code");
        main.post(()->{Home home=this.home;if(home!=null&&!home.isDestroyed())new AlertDialog.Builder(home).setTitle(link.tr("Web devices","Dispositivos web","网页设备")).setView(qrView(home,SERVICE+"/#pair="+code)).setMessage(link.tr("Scan the QR code with your phone to pair it at once, or open Arcus Web in a browser and enter this code (another of your devices can also join with it):","Escanea el código QR con el móvil para vincularlo al instante, o abre Arcus Web en un navegador e introduce este código (otro de tus dispositivos también puede unirse con él):","用手机扫二维码就能直接配对；也可以在浏览器打开 Arcus 网页版，输入配对码（你的另一台设备也可以用这个码加入）：")+"\n"+SERVICE+"\n\n"+code.substring(0,4)+" "+code.substring(4)+"\n\n"+link.tr("Valid for 5 minutes, single use.","Válido 5 minutos, un solo uso.","5 分钟内有效，仅可使用一次。")).setNeutralButton(link.tr("New code","Otro código","换一个码"),(dialog,index)->issue()).setPositiveButton(android.R.string.ok,null).show();});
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
            long wait=failed?Math.min(delay(),Math.min(60000,5000L<<Math.min(failures-1,4))):delay();
            main.post(()->{polling=false;if(running){main.removeCallbacks(this);main.postDelayed(this,wait);}});
        });
    }};
    void start(){running=true;main.removeCallbacks(tick);main.post(tick);}
    void stop(){running=false;main.removeCallbacks(tick);}
    void close(){stop();io.execute(db::close);io.shutdown();}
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
                ContentValues values=new ContentValues();
                values.put("seq",m.getLong("seq"));values.put("peer",m.getString(sent?"recipient":"sender"));
                values.put("outgoing",sent?1:0);values.put("body",m.getString("body"));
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
            boolean changed=!peers.toString().equals(next.toString());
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
                    try{poll();}catch(Exception ignored){}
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
                submit(()->{api("rename",new JSONObject().put("peer",id).put("name",value));poll();});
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
        try(Cursor c=db.rawQuery("SELECT seq,outgoing,body,file FROM messages WHERE peer=? ORDER BY seq",new String[]{peer})){
            while(c.moveToNext()){
                Chats.Msg m=new Chats.Msg();m.id=String.valueOf(c.getLong(0));m.peer=peer;m.out=c.getInt(1)==1;
                m.body=c.isNull(3)?c.getString(2):c.getString(3);m.kind=c.isNull(3)?"text":Chats.kind(m.body);out.add(m);
            }
        }
        return out;
    }
    void sendText(String peer,String text){
        active();
        submit(()->{api("send",new JSONObject().put("to",peer).put("id",Link.id()).put("body",text));poll();});
    }
    void sendFiles(String peer,List<Uri> uris){
        active();
        submit(()->{
            for(Uri uri:uris){
                String name="file";long size;
                try(Cursor c=context.getContentResolver().query(uri,new String[]{OpenableColumns.DISPLAY_NAME,OpenableColumns.SIZE},null,null,null)){
                    if(c==null||!c.moveToFirst())throw new IOException("unreadable");name=c.getString(0);size=c.getLong(1);
                }
                if(size>32L*1024*1024)throw new IOException(link.tr("Web files are limited to 32 MiB","Los archivos web tienen un límite de 32 MiB","网页设备单个文件限 32 MiB"));
                ByteArrayOutputStream bytes=new ByteArrayOutputStream();
                try(InputStream in=context.getContentResolver().openInputStream(uri)){if(in==null)throw new IOException("unreadable");Link.copy(in,bytes,size);}
                api("send",new JSONObject().put("to",peer).put("id",Link.id()).put("body","").put("file",name)
                    .put("data",android.util.Base64.encodeToString(bytes.toByteArray(),android.util.Base64.NO_WRAP)));
            }
            poll();
        });
    }
    /** Downloads an attachment into the cache and lets the user pick where to keep it. */
    void save(String seq,String name){
        submit(()->{
            JSONObject data=request("file-json",new JSONObject().put("seq",Long.parseLong(seq)),token());
            File out=new File(context.getCacheDir(),name);
            try(FileOutputStream f=new FileOutputStream(out)){f.write(android.util.Base64.decode(data.getString("data"),android.util.Base64.DEFAULT));}
            main.post(()->{Home h=home;if(h!=null)h.exportFile(out,false);});
        });
    }
}
