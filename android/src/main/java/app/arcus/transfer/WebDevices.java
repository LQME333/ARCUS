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
    private final ExecutorService fetch = Executors.newCachedThreadPool();
    WebDevices(Link link) {
        this.link = link;
        this.context = link.context;
        db = context.openOrCreateDatabase("web-chat", 0, null);
        db.execSQL("CREATE TABLE IF NOT EXISTS messages(seq INTEGER PRIMARY KEY,peer TEXT,body TEXT,file TEXT,outgoing INTEGER)");
    }
    private JSONObject request(String operation, JSONObject payload, String token) throws Exception {
        HttpURLConnection conn = (HttpURLConnection)new URL(SERVICE + "/api/" + operation).openConnection();
        try {
            conn.setInstanceFollowRedirects(false);
            conn.setRequestMethod("POST"); conn.setConnectTimeout(6000); conn.setReadTimeout(60000);
            conn.setRequestProperty("Content-Type","application/json");
            conn.setRequestProperty("Authorization","Bearer " + token); conn.setDoOutput(true);
            try(OutputStream out=conn.getOutputStream()) {out.write(payload.toString().getBytes(StandardCharsets.UTF_8));}
            int status=conn.getResponseCode();
            try(InputStream in=status==200?conn.getInputStream():conn.getErrorStream()) {
                if(in==null)throw new IOException("HTTP "+status);
                java.io.BufferedReader reader=new java.io.BufferedReader(new InputStreamReader(in,StandardCharsets.UTF_8));
                StringBuilder value=new StringBuilder(); String line;
                while((line=reader.readLine())!=null)value.append(line);
                JSONObject json=new JSONObject(value.toString());
                if(status!=200)throw new IOException(json.optString("error","HTTP "+status));
                return json;
            }
        }finally{conn.disconnect();}
    }
    private String token(){return link.prefs.getString("webSecret","");}
    private JSONObject api(String op,JSONObject b)throws Exception{return request(op,b,token());}
    interface Work {void run()throws Exception;}
    private void submit(Work work){
        io.execute(()->{try{work.run();}catch(Exception e){main.post(()->{Home h=home;if(h!=null&&!h.isDestroyed())h.toast(e.getMessage());});}});
    }
    void pair(){
        if(!token().isEmpty()){issue();return;}
        EditText key=new EditText(home);
        key.setHint(link.tr("One-time registration credential","Credencial de registro de un solo uso","一次性设备注册凭据"));
        key.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD);
        new AlertDialog.Builder(home).setTitle(link.tr("Web devices","Dispositivos web","网页设备")).setView(key).setNegativeButton(android.R.string.cancel,null)
            .setPositiveButton(link.tr("Register","Registrar","注册"),(dialog,index)->{
                String ticket=key.getText().toString().trim();
                submit(()->{
                    String secret=link.prefs.getString("webRegistrationSecret","");
                    if(secret.isEmpty()){
                        byte[] bytes=new byte[32];new SecureRandom().nextBytes(bytes);
                        StringBuilder hex=new StringBuilder();
                        for(byte b:bytes)hex.append(String.format(java.util.Locale.ROOT,"%02x",b&255));
                        secret=hex.toString();
                        link.prefs.edit().putString("webRegistrationSecret",secret).commit();
                    }
                    request("enroll",new JSONObject().put("id",link.fingerprint).put("name",link.prefs.getString("alias",Build.MODEL)).put("secret",secret),ticket);
                    link.prefs.edit().putString("webSecret",secret).remove("webRegistrationSecret").commit();
                    showCode();
                });
            }).show();
    }
    private void issue(){submit(this::showCode);}
    private void showCode()throws Exception{
        String code=api("code",new JSONObject()).getString("code");
        main.post(()->{Home home=this.home;if(home!=null&&!home.isDestroyed())new AlertDialog.Builder(home).setTitle(link.tr("Web devices","Dispositivos web","网页设备")).setMessage(link.tr("Open Arcus Web in a browser and enter this code:","Abre Arcus Web en un navegador e introduce este código:","在浏览器打开 Arcus 网页版，输入配对码：")+"\n"+SERVICE+"\n\n"+code.substring(0,4)+" "+code.substring(4)+"\n\n"+link.tr("Valid for 5 minutes, single use.","Válido 5 minutos, un solo uso.","5 分钟内有效，仅可使用一次。")).setNeutralButton(link.tr("New code","Otro código","换一个码"),(dialog,index)->issue()).setPositiveButton(android.R.string.ok,null).show();});
    }
    private final Runnable tick=new Runnable(){public void run(){
        if(!running)return;
        if(token().isEmpty()){main.postDelayed(this,3000);return;}
        if(polling)return; // one poll at a time, even if start() is called again
        polling=true;
        io.execute(()->{
            // Some phones cut background network silently; bound each poll so the loop always continues.
            java.util.concurrent.Future<?> f=fetch.submit(()->{poll();return null;});
            try{f.get(25,java.util.concurrent.TimeUnit.SECONDS);}
            catch(Exception e){f.cancel(true);android.util.Log.w("ArcusWeb","sync failed: "+e);}
            finally{main.post(()->{polling=false;if(running){main.removeCallbacks(this);main.postDelayed(this,3000);}});}
        });
    }};
    void start(){running=true;main.removeCallbacks(tick);main.post(tick);}
    void stop(){running=false;main.removeCallbacks(tick);}
    void close(){stop();io.execute(db::close);io.shutdown();}
    private void poll()throws Exception{
        long after=android.database.DatabaseUtils.longForQuery(db,"SELECT coalesce(max(seq),0) FROM messages",null);
        JSONObject state=api("state",new JSONObject().put("after",after));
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
                if(inserted&&!sent)link.markUnread(m.getString("sender"));
                if(inserted&&!sent&&link.ui==null){
                    String from=m.getString("sender"),who=from;
                    for(int k=0;k<next.length();k++){JSONObject p=next.optJSONObject(k);if(from.equals(p.optString("id")))who=p.optString("name",from);}
                    Notify.message(context,link,who,m.isNull("file")?m.getString("body"):m.getString("file"));
                }
            }
            db.setTransactionSuccessful();
        }finally{db.endTransaction();}
        main.post(()->{
            if(!running)return;
            boolean changed=!peers.toString().equals(next.toString());
            peers=next;
            Home h=home;if(h!=null&&(changed||rows.length()>0))h.refresh();
        });
    }
    /** Asks twice, then removes the web device from the service and its chat rows from this phone. */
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
                    poll();
                    main.post(after);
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
        submit(()->{api("send",new JSONObject().put("to",peer).put("id",Link.id()).put("body",text));poll();});
    }
    void sendFiles(String peer,List<Uri> uris){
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
