package app.arcus.transfer;

import android.app.*;
import android.content.*;
import android.content.res.Configuration;
import android.content.pm.PackageManager;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.*;
import android.provider.DocumentsContract;
import android.text.TextUtils;
import android.view.*;
import android.widget.*;
import java.io.File;
import java.util.*;

public final class Home extends Activity {
    Link link; WebDevices web; LinearLayout page; ScrollView scroll; boolean settings,dark;
    String chatPeer, draft = ""; EditText draftView; boolean pickConversation, exportKeep;
    int ink,accent,muted,glass,well; String target; File exporting;
    AlertDialog offerDialog;
    String lastClipboard;
    final ClipboardManager.OnPrimaryClipChangedListener clipListener = this::sendClipboard;
    ClipboardManager clipboard() { return getSystemService(ClipboardManager.class); }
    void sendClipboard() {
        if (!hasWindowFocus() || !link.prefs.getBoolean("clipboard", false)) return;
        ClipData clip = clipboard().getPrimaryClip();
        if (clip == null || clip.getItemCount() == 0 || clip.getItemAt(0).getText() == null) return;
        String text = clip.getItemAt(0).getText().toString();
        if (text.equals(lastClipboard)) return;
        lastClipboard = text;
        link.clipboard.send(text);
    }
    void applyClipboard(String text) {
        main.post(() -> {
            if (link.ui != this || !hasWindowFocus() || !link.prefs.getBoolean("clipboard", false)) return;
            lastClipboard = text;
            clipboard().setPrimaryClip(ClipData.newPlainText("Arcus", text));
        });
    }
    final Handler main=new Handler(Looper.getMainLooper());
    String t(String en,String es,String zh){return link.tr(en,es,zh);}
    int dp(float v){return Math.round(v*getResources().getDisplayMetrics().density);}
    @Override public void onCreate(Bundle b){super.onCreate(b);link=Link.get(this);web=link.web;web.home=this;askNotifications();
        if(b!=null){settings=b.getBoolean("settings");target=b.getString("peer");chatPeer=b.getString("chat");exportKeep=b.getBoolean("keep");String f=b.getString("export");if(f!=null)exporting=new File(f);}
        openFromNotification(getIntent());
        draw();
    }
    @Override protected void onNewIntent(Intent i){super.onNewIntent(i);setIntent(i);openFromNotification(i);draw();}
    /** A message notification opens its conversation. */
    void openFromNotification(Intent i){String peer=i==null?null:i.getStringExtra("openChat");if(peer==null)return;i.removeExtra("openChat");chatPeer=peer;settings=false;link.markRead(peer);}
    @Override public void onSaveInstanceState(Bundle b){super.onSaveInstanceState(b);b.putBoolean("settings",settings);b.putString("peer",target);b.putString("chat",chatPeer);b.putBoolean("keep",exportKeep);if(exporting!=null)b.putString("export",exporting.getAbsolutePath());}
    @Override protected void onStart(){super.onStart();Notify.reset(this);web.start();clipboard().addPrimaryClipChangedListener(clipListener);link.ui=this;link.jobs.execute(link::start);draw();}
    @Override protected void onStop(){super.onStop();if(!link.background)web.stop();clipboard().removePrimaryClipChangedListener(clipListener);if(link.ui==this)link.ui=null;if(offerDialog!=null)offerDialog.cancel();link.jobs.execute(link::idle);}
    @Override public void onConfigurationChanged(Configuration c){super.onConfigurationChanged(c);draw();}
    @Override protected void onDestroy(){if(web.home==this)web.home=null;super.onDestroy();}
    /** Asks once, on first launch, so background reception can show messages and files. */
    void askNotifications(){
        if(Build.VERSION.SDK_INT<33||link.prefs.getBoolean("askedNotifications",false))return;
        link.prefs.edit().putBoolean("askedNotifications",true).apply();
        if(checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=PackageManager.PERMISSION_GRANTED)
            requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"},9);
    }
    @Override public void onBackPressed(){if(settings){settings=false;draw();}else if(chatPeer!=null&&!wide()){chatPeer=null;draw();}else super.onBackPressed();}
    @Override public void onWindowFocusChanged(boolean focused) {
        super.onWindowFocusChanged(focused);
        if (focused && link != null) sendClipboard();
    }
    void refresh(){main.post(()->{if(link.ui==this && (!settings||Reception.deadline!=shownDeadline))draw();});}
    long shownDeadline;
    GradientDrawable shape(int color,int radius){GradientDrawable d=new GradientDrawable();d.setColor(color);d.setCornerRadius(dp(radius));return d;}
    TextView label(String s,int size,int color){TextView v=new TextView(this);v.setText(s);v.setTextSize(size);v.setTextColor(color);v.setGravity(Gravity.CENTER_VERTICAL);return v;}
    void pad(View v,int x,int y){v.setPadding(dp(x),dp(y),dp(x),dp(y));}
    LinearLayout column(){LinearLayout l=new LinearLayout(this);l.setOrientation(LinearLayout.VERTICAL);return l;}
    LinearLayout row(){LinearLayout r=new LinearLayout(this);r.setGravity(Gravity.CENTER_VERTICAL);return r;}
    void grow(LinearLayout r,View v){r.addView(v,new LinearLayout.LayoutParams(0,-2,1));}
    void add(View v,int gap){LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,-2);p.topMargin=dp(gap);page.addView(v,p);}
    LinearLayout card(){LinearLayout c=column();pad(c,14,10);GradientDrawable bg=shape(glass,18);bg.setStroke(dp(1),dark?0x28ffffff:0x70ffffff);c.setBackground(bg);return c;}
    ImageButton icon(int res,String desc,Runnable action){ImageButton b=new ImageButton(this);b.setImageResource(res);b.setScaleType(ImageView.ScaleType.FIT_CENTER);b.setColorFilter(accent);pad(b,11,11);b.setBackground(shape(well,24));b.setContentDescription(desc);b.setOnClickListener(v->action.run());return b;}
    void iconAt(LinearLayout row,View icon){row.addView(icon,dp(44),dp(44));}
    void heading(String s){TextView h=label(s,17,ink);h.setTypeface(null,Typeface.BOLD);add(h,18);}
    void draw(){
        int scrollY=scroll==null?0:scroll.getScrollY();
        dark=link.prefs.getBoolean("dark",(getResources().getConfiguration().uiMode&48)==32);
        ink=dark?0xfff6eff9:0xff281f31;accent=dark?0xffdcbef6:0xff663e89;muted=dark?0xffd4c6da:0xff615366;
        glass=dark?0xb32c2535:0xaafdfbff;well=dark?0xff453650:0xffeee4f3;
        FrameLayout outer=new FrameLayout(this);
        outer.setBackground(new GradientDrawable(GradientDrawable.Orientation.TL_BR,dark?new int[]{0xff38294d,0xff261e30,0xff3c2b25}:new int[]{0xffdfd3f6,0xfff6edf1,0xfff9e2cc}));
        getWindow().setStatusBarColor(dark?0xff38294d:0xffdfd3f6);getWindow().setNavigationBarColor(dark?0xff3c2b25:0xfff9e2cc);
        getWindow().getDecorView().setSystemUiVisibility(dark?0:View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR|View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
        if(draftView!=null)draft=draftView.getText().toString();
        boolean typing=draftView!=null&&draftView.hasFocus();draftView=null;
        String title=settings?t("Settings","Ajustes","设置"):link.prefs.getString("alias",Build.MODEL);
        if(wide()&&!settings){
            // Landscape tablet: devices on the left, files and chat of the selected device on the right.
            LinearLayout split=row();split.setGravity(Gravity.TOP);pad(split,8,8);
            scroll=new ScrollView(this);page=column();pad(page,16,12);scroll.addView(page);
            split.addView(scroll,new LinearLayout.LayoutParams(Math.min(dp(420),getResources().getDisplayMetrics().widthPixels*2/5),-1));
            View right=chatPeer!=null?conversation(true):placeholder();
            LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(0,-1,1);lp.setMargins(dp(4),dp(8),dp(8),dp(8));
            split.addView(right,lp);outer.addView(split,new FrameLayout.LayoutParams(-1,-1));setContentView(outer);
            TextView header=label(title,27,ink);header.setTypeface(null,Typeface.BOLD);add(header,0);
            homePage();
        }else if(chatPeer!=null&&!settings){
            scroll=null;outer.addView(conversation(false),new FrameLayout.LayoutParams(Math.min(getResources().getDisplayMetrics().widthPixels,dp(720)),-1,Gravity.CENTER_HORIZONTAL));
            setContentView(outer);
        }else{
            scroll=new ScrollView(this);int w=Math.min(getResources().getDisplayMetrics().widthPixels,dp(720));
            outer.addView(scroll,new FrameLayout.LayoutParams(w,-1,Gravity.CENTER_HORIZONTAL));page=column();pad(page,20,16);scroll.addView(page);setContentView(outer);
            TextView header=label(title,27,ink);header.setTypeface(null,Typeface.BOLD);add(header,0);
            if(settings)settingsPage();else homePage();
        }
        if(draftView!=null){draftView.setText(draft);draftView.setSelection(draft.length());if(typing)draftView.requestFocus();}
        shownDeadline=Reception.deadline;ScrollView sv=scroll;if(scrollY>0&&sv!=null)sv.post(()->sv.scrollTo(0,scrollY));
    }
    void homePage(){
        LinearLayout actions=row();iconAt(actions,icon(R.drawable.arcus_action_settings,t("Settings","Ajustes","设置"),()->{settings=true;draw();}));
        grow(actions,new View(this));actions.addView(webButton(),new LinearLayout.LayoutParams(-2,dp(44)));gap(actions);
        iconAt(actions,icon(dark?R.drawable.arcus_action_light:R.drawable.arcus_action_dark,t("Change theme","Cambiar tema","切换主题"),()->{link.prefs.edit().putBoolean("dark",!dark).apply();draw();}));add(actions,16);
        heading(t("Nearby devices","Dispositivos cercanos","附近的设备"));
        if(link.peers.isEmpty()&&web.isEmpty()&&link.chats.contacts().isEmpty())add(label(t("Looking on Wi-Fi…","Buscando en la red Wi-Fi…","正在 Wi-Fi 中寻找设备…"),15,muted),10);
        for(Map.Entry<String,Link.Peer> e:new TreeMap<>(link.peers).entrySet()){
            Link.Peer peer=e.getValue();LinearLayout c=card(),r=row();c.addView(r);
            r.addView(deviceTile(peer.icon,accent),dp(42),dp(42));
            LinearLayout name=column();pad(name,10,0);name.addView(label(peer.name,17,ink));name.addView(status(true,t("Online","En línea","在线")));grow(r,name);
            iconAt(r,icon(R.drawable.arcus_action_send,t("Send files","Enviar archivos","发送文件"),()->chooseFiles(e.getKey())));
            gap(r);iconAt(r,chatButton(e.getKey()));
            selectable(c,e.getKey());add(c,8);
        }
        for(String[] w:web.list()){
            LinearLayout c=card(),r=row();c.addView(r);
            r.addView(deviceTile(R.drawable.arcus_action_web,accent),dp(42),dp(42));
            LinearLayout name=column();pad(name,10,0);name.addView(label(w[1],17,ink));name.addView(status(true,t("Web","Web","网页")));grow(r,name);
            iconAt(r,icon(R.drawable.arcus_action_send,t("Send files","Enviar archivos","发送文件"),()->chooseFiles(w[0])));
            gap(r);iconAt(r,chatButton(w[0]));
            selectable(c,w[0]);add(c,8);
        }
        for(Map.Entry<String,String> e:link.chats.contacts().entrySet()){
            if(link.peers.containsKey(e.getKey())||e.getKey().startsWith("web-"))continue;
            LinearLayout c=card(),r=row();c.addView(r);c.setAlpha(0.75f);
            r.addView(deviceTile(Link.Peer.iconFor(link.prefs.getString("kind:"+e.getKey(),"")),muted),dp(42),dp(42));
            LinearLayout name=column();pad(name,10,0);name.addView(label(e.getValue(),17,ink));name.addView(status(false,t("Offline","Sin conexión","离线")));grow(r,name);
            ImageButton send=icon(R.drawable.arcus_action_send,t("Send files","Enviar archivos","发送文件"),()->{});send.setEnabled(false);send.setAlpha(.4f);iconAt(r,send);
            gap(r);iconAt(r,chatButton(e.getKey()));
            selectable(c,e.getKey());add(c,8);
        }
        LinearLayout clipboardCard = card();
        Switch clipboardToggle = new Switch(this);
        clipboardToggle.setChecked(link.prefs.getBoolean("clipboard", false));
        setting(clipboardCard, t("Sync clipboard", "Sincronizar portapapeles", "同步剪贴板"), clipboardToggle);
        clipboardToggle.setOnCheckedChangeListener((button, enabled) -> {
            // The first time, explain what is shared before turning it on (same as the other apps).
            if (enabled && !link.prefs.getBoolean("clipboardExplained", false)) {
                button.setChecked(false);
                new AlertDialog.Builder(this).setTitle(t("Sync clipboard", "Sincronizar portapapeles", "同步剪贴板"))
                    .setMessage(t("Text you copy on this device is sent to nearby Arcus devices that also sync, and text they copy appears here. Only text is shared, up to 1 MiB at a time.",
                        "El texto que copies en este dispositivo se envía a los dispositivos Arcus cercanos que también sincronizan, y lo que ellos copien aparecerá aquí. Solo se comparte texto, hasta 1 MiB cada vez.",
                        "开启后，你在这台设备上复制的文字会发送给附近同样开启了同步的 Arcus 设备，它们复制的文字也会出现在这里的剪贴板中。只同步文字，单次最多 1 MiB。"))
                    .setNegativeButton(android.R.string.cancel, null)
                    .setPositiveButton(t("Turn on", "Activar", "开启"), (d, k) -> {
                        link.prefs.edit().putBoolean("clipboardExplained", true).apply();
                        button.setChecked(true);
                    }).show();
                return;
            }
            link.prefs.edit().putBoolean("clipboard", enabled).apply();
            link.jobs.execute(link.clipboard::update);
        });
        add(clipboardCard, 12);
        File[] files=link.inbox.listFiles(f -> f.isFile() && !link.autoSaving.contains(f));
        if(files!=null&&files.length>0){heading(t("Received files","Archivos recibidos","收到的文件"));Arrays.sort(files,(a,b)->Long.compare(b.lastModified(),a.lastModified()));
            for(File f:files){LinearLayout c=card(),r=row();grow(r,label(f.getName(),16,ink));iconAt(r,icon(android.R.drawable.stat_sys_download,t("Save","Guardar","保存"),()->exportFile(f)));c.addView(r);add(c,6);
                c.setOnLongClickListener(v->{new AlertDialog.Builder(this).setMessage(f.getName()).setPositiveButton(t("Discard","Descartar","丢弃"),(d,k)->{if(f.delete())draw();}).setNegativeButton(android.R.string.cancel,null).show();return true;});}
        }
        if(!link.status.isEmpty())add(label(link.status,14,muted),14);
    }
    /** Device icon on a 42×42 rounded tile, as on the other platforms. */
    ImageView deviceTile(int res,int color){ImageView v=new ImageView(this);v.setImageResource(res);v.setColorFilter(color);v.setBackground(shape(well,12));pad(v,9,9);return v;}
    TextView action(String name,Runnable fn){TextView v=label(name,15,accent);pad(v,10,6);v.setMinHeight(dp(44));v.setMaxLines(1);v.setEllipsize(TextUtils.TruncateAt.END);v.setOnClickListener(w->fn.run());return v;}
    void setting(LinearLayout c,String title,View control){
        LinearLayout r=row();r.setMinimumHeight(dp(48));grow(r,label(title,15,ink));r.addView(control);c.addView(r);
    }
    void settingsPage(){
        add(action("‹  "+t("Back","Volver","返回"),()->{settings=false;draw();}),8);
        LinearLayout c=card();add(c,6);c.addView(label(t("Device name","Nombre del dispositivo","设备名称"),14,muted));
        LinearLayout edit=row();EditText name=new EditText(this);name.setTextColor(ink);name.setTextSize(16);name.setSingleLine();name.setText(link.prefs.getString("alias",Build.MODEL));grow(edit,name);
        edit.addView(action(t("Save","Guardar","保存"),()->{String s=name.getText().toString().trim();if(!s.isEmpty()&&s.getBytes(java.nio.charset.StandardCharsets.UTF_8).length<=256){link.prefs.edit().putString("alias",s).apply();web.renameSelf(s);toast(t("Saved","Guardado","已保存"));}}));c.addView(edit);
        Switch sw=new Switch(this);sw.setChecked(link.prefs.getBoolean("auto",false));setting(c,t("Auto-save incoming files","Guardar automáticamente","自动保存收到的文件"),sw);sw.setOnCheckedChangeListener((v,b)->{link.prefs.edit().putBoolean("auto",b).apply();if(!b)stopService(new Intent(this,Reception.class));draw();});
        String tree=link.prefs.getString("tree",""),dir="Download/Arcus";
        if(!tree.isEmpty()){String path=DocumentsContract.getTreeDocumentId(Uri.parse(tree));dir=path.substring(Math.max(path.lastIndexOf('/'),path.lastIndexOf(':'))+1);}
        TextView folder=action(dir+"  ›",()->startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE),2));folder.setMaxWidth(dp(160));setting(c,t("Save folder","Carpeta de destino","保存位置"),folder);
        // Same background-reception choices as HarmonyOS.
        String[] lengths={t("15 min","15 min","15 分钟"),t("30 min","30 min","30 分钟"),t("1 h","1 h","1 小时"),t("3 h","3 h","3 小时"),t("8 h","8 h","8 小时"),t("Always","Siempre","一直开启")};
        int[] minutes={15,30,60,180,480,0};int pick=link.prefs.getInt("duration",1);
        TextView duration=action((Reception.deadline!=0?lengths[pick]:t("Choose duration","Elegir duración","选择时长"))+"  ›",()->new AlertDialog.Builder(this).setItems(lengths,(d,k)->{
            link.prefs.edit().putInt("duration",k).apply();if(Build.VERSION.SDK_INT>=33&&checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=PackageManager.PERMISSION_GRANTED)requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"},8);
            startForegroundService(new Intent(this,Reception.class).putExtra("minutes",minutes[k]));
            backgroundTip();
        }).show());duration.setEnabled(sw.isChecked());duration.setAlpha(sw.isChecked()?1f:0.5f);setting(c,t("Background reception","Recepción en segundo plano","后台接收"),duration);
        if(Reception.deadline!=0)c.addView(action(t("End now","Finalizar","提前结束"),()->stopService(new Intent(this,Reception.class))));
        String[] langs={t("System","Sistema","跟随系统"),"简体中文","Español","English"},codes={"","zh","es","en"};
        setting(c,t("Language","Idioma","语言"),action(langs[Math.max(0,Arrays.asList(codes).indexOf(link.prefs.getString("lang","")))]+"  ›",()->new AlertDialog.Builder(this).setItems(langs,(d,k)->{link.prefs.edit().putString("lang",codes[k]).apply();link.status="";draw();}).show()));
        String version="";try{version=getPackageManager().getPackageInfo(getPackageName(),0).versionName;}catch(Exception ignored){}
        TextView about=label("Arcus "+version,13,muted);pad(about,0,10);c.addView(about);
    }
    void chooseFiles(String fingerprint){chooseFiles(fingerprint,false);}
    void chooseFiles(String fingerprint,boolean conversation){pickConversation=conversation;if(fingerprint.startsWith("web-")){target=fingerprint;
        startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE,true),1);return;}
        if(link.sending){toast(t("Transfer in progress","Envío en curso","正在发送"));return;}target=fingerprint;pickerPeer=link.peers.get(fingerprint);
        startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE,true),1);}
    void exportFile(File f){exportFile(f,false);}
    void exportFile(File f,boolean keep){exporting=f;exportKeep=keep;startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT).setType("application/octet-stream").putExtra(Intent.EXTRA_TITLE,f.getName()),3);}
    @Override protected void onActivityResult(int req,int result,Intent data){super.onActivityResult(req,result,data);if(result!=RESULT_OK||data==null)return;
        if(req==1){ArrayList<Uri> list=new ArrayList<>();ClipData clip=data.getClipData();if(clip!=null)for(int i=0;i<clip.getItemCount();i++)list.add(clip.getItemAt(i).getUri());else if(data.getData()!=null)list.add(data.getData());
            if(target!=null&&target.startsWith("web-")){web.sendFiles(target,list);return;}
            Link.Peer p=target==null?null:link.peers.get(target);if(p==null)p=pickerPeer;
            if(list.size()>30)toast(t("Maximum 30 files","Máximo 30 archivos","最多选择 30 个文件"));else if(p!=null)link.send(p,list,pickConversation);else toast(t("Device offline","Dispositivo desconectado","设备已离线"));
        }else if(req==2&&data.getData()!=null){Uri u=data.getData();try{getContentResolver().takePersistableUriPermission(u,Intent.FLAG_GRANT_READ_URI_PERMISSION|Intent.FLAG_GRANT_WRITE_URI_PERMISSION);link.prefs.edit().putString("tree",u.toString()).apply();draw();}catch(Exception e){toast(e.toString());}}
        else if(req==3&&exporting!=null&&data.getData()!=null){File f=exporting;Uri u=data.getData();exporting=null;boolean keep=exportKeep;link.jobs.execute(()->{try{if(keep)Storage.copyOut(this,f,u);else Storage.export(this,f,u);link.report(t("Saved: ","Guardado: ","已保存：")+f.getName());}catch(Exception e){link.report(e.toString());}});}
    }
    Link.Peer pickerPeer;
    void toast(String s){Toast.makeText(this,s,Toast.LENGTH_SHORT).show();}
    void confirm(Link.Offer o){runOnUiThread(()->{
        if(link.ui!=this||isFinishing()){link.answer(o,false);return;}
        String first=o.files.optJSONObject(o.files.keys().next()).optString("fileName");
        offerDialog=new AlertDialog.Builder(this).setTitle(o.alias).setMessage(first+" · "+o.files.length()+t(" file(s)"," archivo(s)"," 个文件"))
            .setPositiveButton(t("Accept","Aceptar","接收"),(d,k)->link.answer(o,true)).setNegativeButton(t("Reject","Rechazar","拒绝"),(d,k)->link.answer(o,false))
            .setOnCancelListener(d->link.answer(o,false)).show();
        AlertDialog dialog=offerDialog;main.postDelayed(()->{if(dialog.isShowing())dialog.dismiss();},60000);
    });}
    // ---- Conversations: full screen in portrait, right-hand pane in landscape ----
    /** Status line with a green dot when online and a grey ring when offline. */
    TextView status(boolean online,String text){
        TextView v=label("",13,muted);android.text.SpannableString s=new android.text.SpannableString((online?"● ":"○ ")+text);
        s.setSpan(new android.text.style.ForegroundColorSpan(online?0xff4ade80:0xff82909a),0,1,0);v.setText(s);return v;
    }
    /** Some vendors cut network for background apps; explain once and offer the app's system settings. */
    void backgroundTip(){
        if(link.prefs.getBoolean("backgroundTip",false))return;
        link.prefs.edit().putBoolean("backgroundTip",true).apply();
        new AlertDialog.Builder(this).setTitle(t("Background reception","Recepción en segundo plano","后台接收"))
            .setMessage(t("Nearby devices can reach Arcus in the background. Some phones also block internet for apps in the background, so web device messages may wait until you open Arcus. You can allow Arcus to run in the background in the system settings.",
                "Los dispositivos cercanos pueden comunicarse con Arcus en segundo plano. Algunos teléfonos bloquean internet a las apps en segundo plano, así que los mensajes web pueden esperar hasta que abras Arcus. Puedes permitir que Arcus funcione en segundo plano en los ajustes del sistema.",
                "后台接收时，附近的设备可以正常给 Arcus 发消息和文件。部分手机会在后台切断应用的外网，网页设备的消息可能要等打开 Arcus 后才收到。可以在系统设置里允许 Arcus 后台运行。"))
            .setNegativeButton(t("Later","Más tarde","以后再说"),null)
            .setPositiveButton(t("Open settings","Abrir ajustes","打开系统设置"),(d,k)->{
                try{startActivity(new Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,Uri.parse("package:"+getPackageName())));}catch(Exception ignored){}
            }).show();
    }
    boolean wide(){Configuration c=getResources().getConfiguration();return c.orientation==Configuration.ORIENTATION_LANDSCAPE&&c.screenWidthDp>=600;}
    void selectable(LinearLayout card,String id){
        card.setOnClickListener(v->{chatPeer=id;draw();});
        if(wide()&&id.equals(chatPeer)){GradientDrawable bg=shape(glass,18);bg.setStroke(dp(2),accent);card.setBackground(bg);}
    }
    View placeholder(){
        LinearLayout box=column();box.setGravity(Gravity.CENTER);box.setBackground(shape(glass,22));
        ImageView logo=new ImageView(this);logo.setImageResource(R.drawable.arcus);box.addView(logo,dp(72),dp(72));
        TextView hint=label(t("Choose a device to see its files and messages","Elige un dispositivo para ver sus archivos y mensajes","选择一台设备，查看文件和聊天"),15,muted);
        hint.setGravity(Gravity.CENTER);pad(hint,24,14);box.addView(hint);return box;
    }
    String peerName(String id){
        if(id.startsWith("web-")){String n=web.name(id);return n==null?"Web":n;}
        Link.Peer p=link.peers.get(id);if(p!=null)return p.name;String n=link.chats.contacts().get(id);return n==null?id:n;
    }
    /** Globe button for web devices, same place and wording as on the Mac and Windows: 远程 / Web. */
    TextView webButton(){
        TextView b=label(t("Web","Web","远程"),15,ink);b.setTypeface(null,Typeface.BOLD);pad(b,14,0);
        android.graphics.drawable.Drawable globe=getDrawable(R.drawable.arcus_action_web).mutate();globe.setTint(accent);
        globe.setBounds(0,0,dp(20),dp(20));b.setCompoundDrawables(globe,null,null,null);b.setCompoundDrawablePadding(dp(7));
        b.setBackground(shape(well,22));b.setContentDescription(t("Web devices","Dispositivos web","网页设备"));b.setOnClickListener(v->web.pair());
        return b;
    }
    void gap(LinearLayout row){row.addView(new View(this),dp(8),1);}
    /** Round chat button like the send button, with a green dot while the conversation has unread messages. */
    View chatButton(String id){
        FrameLayout f=new FrameLayout(this);
        f.addView(icon(R.drawable.arcus_action_chat,t("Chat","Chat","聊天"),()->{chatPeer=id;draw();}),new FrameLayout.LayoutParams(dp(44),dp(44)));
        if(link.unread(id)){
            View dot=new View(this);GradientDrawable d=new GradientDrawable();d.setShape(GradientDrawable.OVAL);d.setColor(0xff4ade80);d.setStroke(dp(2),dark?0xff2c2535:0xffffffff);dot.setBackground(d);
            f.addView(dot,new FrameLayout.LayoutParams(dp(12),dp(12),Gravity.TOP|Gravity.END));
        }
        return f;
    }
    View conversation(boolean split){
        String id=chatPeer;link.markRead(id);boolean isWeb=id.startsWith("web-");Link.Peer peer=link.peers.get(id);
        boolean online=isWeb?web.name(id)!=null:peer!=null;String name=peerName(id);
        LinearLayout col=column();pad(col,16,12);if(split)col.setBackground(shape(glass,22));
        LinearLayout head=row();
        if(!split){TextView back=action("‹",()->{chatPeer=null;draw();});back.setTextSize(26);head.addView(back);}
        LinearLayout titles=column();TextView n=label(name,19,ink);n.setTypeface(null,Typeface.BOLD);n.setMaxLines(1);n.setEllipsize(TextUtils.TruncateAt.END);titles.addView(n);
        titles.addView(status(online,isWeb?t("Web device","Dispositivo web","网页设备"):online?t("Online","En línea","在线"):t("Offline","Sin conexión","离线")));
        grow(head,titles);
        TextView more=action("⋯",()->menu(id,name,isWeb));more.setTextSize(22);head.addView(more);
        col.addView(head);
        View line=new View(this);line.setBackgroundColor(dark?0x22ffffff:0x1a3c1e6e);col.addView(line,new LinearLayout.LayoutParams(-1,dp(1)));
        ScrollView sv=new ScrollView(this);LinearLayout list=column();pad(list,0,10);sv.addView(list);
        List<Chats.Msg> all=isWeb?web.messages(id):link.chats.list(id);
        if(!id.equals(filterPeer)){filterPeer=id;filterQuery="";filterDays=0;filterKind="";}
        List<Chats.Msg> msgs=filtered(all);
        if(filtering()){LinearLayout bar=row();grow(bar,label(filterSummary(),13,muted));bar.addView(action(t("Clear","Borrar","清除"),()->{filterQuery="";filterDays=0;filterKind="";draw();}));list.addView(bar);}
        if(msgs.isEmpty()){TextView empty=label(all.isEmpty()?t("No messages yet","Aún no hay mensajes","还没有消息"):t("No matching messages","No hay mensajes que coincidan","没有符合条件的记录"),14,muted);empty.setGravity(Gravity.CENTER);pad(empty,0,40);list.addView(empty,new LinearLayout.LayoutParams(-1,-2));}
        for(Chats.Msg m:msgs){
            LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,-2);lp.gravity=m.out?Gravity.END:Gravity.START;lp.topMargin=dp(8);
            list.addView(bubble(m,isWeb),lp);
        }
        col.addView(sv,new LinearLayout.LayoutParams(-1,0,1));sv.post(()->sv.fullScroll(View.FOCUS_DOWN));
        LinearLayout composer=row();pad(composer,0,6);
        boolean canSend=online&&(isWeb||peer.chat);
        ImageButton attach=icon(R.drawable.arcus_action_send,t("Send files","Enviar archivos","发送文件"),()->chooseFiles(id,true));
        attach.setEnabled(online);attach.setAlpha(online?1f:.4f);iconAt(composer,attach);
        EditText input=new EditText(this);input.setHint(canSend?t("Message","Mensaje","输入消息"):t("Device is offline","El dispositivo no está conectado","设备不在线"));
        input.setEnabled(canSend);input.setTextColor(ink);input.setHintTextColor(muted);input.setBackground(shape(well,14));pad(input,14,10);input.setMaxLines(4);
        draftView=input;LinearLayout.LayoutParams ip=new LinearLayout.LayoutParams(0,-2,1);ip.setMargins(dp(8),0,dp(8),0);composer.addView(input,ip);
        TextView send=label(t("Send","Enviar","发送"),15,0xffffffff);send.setTypeface(null,Typeface.BOLD);pad(send,16,10);
        GradientDrawable g=new GradientDrawable(GradientDrawable.Orientation.TL_BR,new int[]{0xffff8a3d,0xff8b5cf6});g.setCornerRadius(dp(14));send.setBackground(g);
        send.setAlpha(canSend?1f:.4f);
        send.setOnClickListener(v->{
            String text=input.getText().toString().trim();
            if(!canSend||text.isEmpty())return;
            if(text.getBytes(java.nio.charset.StandardCharsets.UTF_8).length>4096){toast(t("Message too long","Mensaje demasiado largo","消息太长"));return;}
            input.setText("");draft="";
            if(isWeb)web.sendText(id,text);
            else link.jobs.execute(()->{if(!link.sendChat(peer,text))main.post(()->toast(t("Couldn't send","No se pudo enviar","发送失败")));});
        });
        composer.addView(send);col.addView(composer);
        return col;
    }
    View bubble(Chats.Msg m,boolean isWeb){
        LinearLayout b=column();pad(b,14,9);
        GradientDrawable bg;
        if(m.out){bg=new GradientDrawable(GradientDrawable.Orientation.TL_BR,new int[]{0xffff8a3d,0xff8b5cf6});}else{bg=new GradientDrawable();bg.setColor(well);}
        float r=dp(16),s=dp(6);bg.setCornerRadii(m.out?new float[]{r,r,r,r,s,s,r,r}:new float[]{r,r,r,r,r,r,s,s});b.setBackground(bg);
        int color=m.out?0xffffffff:ink;
        if("text".equals(m.kind)){TextView tv=label(m.body,16,color);tv.setTextIsSelectable(true);tv.setMaxWidth(dp(wide()?420:280));b.addView(tv);return b;}
        if("image".equals(m.kind)&&m.file!=null&&m.file.exists()){
            android.graphics.BitmapFactory.Options o=new android.graphics.BitmapFactory.Options();o.inJustDecodeBounds=true;
            android.graphics.BitmapFactory.decodeFile(m.file.getPath(),o);int sample=1;while(o.outWidth/sample>dp(480))sample*=2;
            o=new android.graphics.BitmapFactory.Options();o.inSampleSize=sample;Bitmap bm=android.graphics.BitmapFactory.decodeFile(m.file.getPath(),o);
            if(bm!=null){ImageView iv=new ImageView(this);iv.setImageBitmap(bm);iv.setAdjustViewBounds(true);iv.setMaxWidth(dp(240));iv.setMaxHeight(dp(240));b.addView(iv);}
        }
        TextView tv=label("📎 "+m.body,15,color);tv.setTypeface(null,Typeface.BOLD);tv.setMaxWidth(dp(260));b.addView(tv);
        if(m.size>0)b.addView(label(android.text.format.Formatter.formatShortFileSize(this,m.size),12,m.out?0xddffffff:muted));
        b.addView(label(t("Tap to save","Toca para guardar","点击保存"),12,m.out?0xddffffff:muted));
        b.setOnClickListener(v->{
            if(isWeb)web.save(m.id,m.body);
            else if(m.file!=null&&m.file.exists())exportFile(m.file,true);
            else toast(t("File no longer available","El archivo ya no está disponible","文件已不存在"));
        });
        return b;
    }
    // ---- Search and filter, same choices as the Mac, HarmonyOS and desktop apps ----
    String filterPeer,filterQuery="",filterKind="";int filterDays=0;
    static final String[] KINDS={"text","image","video","audio","pdf","document","spreadsheet","archive","other"};
    String kindName(String k){switch(k){
        case "text":return t("Messages","Mensajes","文字");case "image":return t("Photos","Fotos","图片");case "video":return t("Videos","Vídeos","视频");
        case "audio":return t("Audio","Audio","音频");case "pdf":return "PDF";case "document":return t("Documents","Documentos","文档");
        case "spreadsheet":return t("Spreadsheets","Hojas de cálculo","表格");case "archive":return t("Archives","Archivos comprimidos","压缩包");
        default:return t("Other","Otros","其他");}}
    static String fileKind(Chats.Msg m){
        if("text".equals(m.kind))return "text";
        String n=m.body==null?"":m.body.toLowerCase(java.util.Locale.ROOT);int dot=n.lastIndexOf('.');String e=dot<0?"":n.substring(dot+1);
        if("image".equals(m.kind)||e.matches("jpe?g|png|gif|webp|bmp|heic|heif|tiff?"))return "image";
        if("video".equals(m.kind)||e.matches("mp4|mov|mkv|webm|3gp|avi|m4v"))return "video";
        if(e.matches("mp3|m4a|aac|wav|flac|ogg|opus"))return "audio";
        if(e.equals("pdf"))return "pdf";
        if(e.matches("docx?|odt|rtf|txt|md|pages|pptx?|key|odp"))return "document";
        if(e.matches("xlsx?|ods|csv|numbers|tsv"))return "spreadsheet";
        if(e.matches("zip|rar|7z|tar|gz|bz2|xz|tgz"))return "archive";
        return "other";
    }
    boolean filtering(){return !filterQuery.isEmpty()||filterDays>0||!filterKind.isEmpty();}
    List<Chats.Msg> filtered(List<Chats.Msg> all){
        if(!filtering())return all;
        long since=filterDays==0?0:System.currentTimeMillis()-filterDays*86400000L;String q=filterQuery.toLowerCase(java.util.Locale.ROOT);
        List<Chats.Msg> out=new ArrayList<>();
        for(Chats.Msg m:all)if(m.date>=since&&(filterKind.isEmpty()||fileKind(m).equals(filterKind))&&(q.isEmpty()||(m.body!=null&&m.body.toLowerCase(java.util.Locale.ROOT).contains(q))))out.add(m);
        return out;
    }
    String filterSummary(){
        List<String> parts=new ArrayList<>();
        if(!filterQuery.isEmpty())parts.add("“"+filterQuery+"”");
        if(filterDays==7)parts.add(t("Last 7 days","Últimos 7 días","最近 7 天"));else if(filterDays==30)parts.add(t("Last 30 days","Últimos 30 días","最近 30 天"));
        if(!filterKind.isEmpty())parts.add(kindName(filterKind));
        return TextUtils.join(" · ",parts);
    }
    void filterDialog(String id,boolean isWeb){
        List<Chats.Msg> all=isWeb?web.messages(id):link.chats.list(id);long bytes=0;for(Chats.Msg m:all)if(!"text".equals(m.kind))bytes+=m.size;
        LinearLayout box=column();pad(box,20,8);
        EditText q=new EditText(this);q.setHint(t("Search messages and filenames","Buscar mensajes y nombres de archivo","搜索消息或文件名"));q.setText(filterQuery);q.setSingleLine(true);box.addView(q);
        String[] times={t("All","Todo","全部"),t("Last 7 days","Últimos 7 días","最近 7 天"),t("Last 30 days","Últimos 30 días","最近 30 天")};int[] days={0,7,30};
        Spinner time=new Spinner(this);time.setAdapter(new ArrayAdapter<>(this,android.R.layout.simple_spinner_dropdown_item,times));time.setSelection(filterDays==7?1:filterDays==30?2:0);box.addView(time);
        String[] kinds=new String[KINDS.length+1];kinds[0]=t("File type","Tipo de archivo","文件类型");for(int i=0;i<KINDS.length;i++)kinds[i+1]=kindName(KINDS[i]);
        Spinner kind=new Spinner(this);kind.setAdapter(new ArrayAdapter<>(this,android.R.layout.simple_spinner_dropdown_item,kinds));kind.setSelection(Math.max(0,Arrays.asList(KINDS).indexOf(filterKind)+1));box.addView(kind);
        box.addView(label(t("Local storage: ","Espacio local: ","本机占用：")+android.text.format.Formatter.formatShortFileSize(this,bytes),13,muted));
        new AlertDialog.Builder(this).setTitle(t("Search and filter","Buscar y filtrar","查找与筛选")).setView(box)
            .setNeutralButton(t("Clear","Borrar","清除"),(d,k)->{filterQuery="";filterDays=0;filterKind="";draw();})
            .setNegativeButton(android.R.string.cancel,null)
            .setPositiveButton(android.R.string.ok,(d,k)->{filterQuery=q.getText().toString().trim();filterDays=days[time.getSelectedItemPosition()];
                int ki=kind.getSelectedItemPosition();filterKind=ki==0?"":KINDS[ki-1];draw();}).show();
    }
    void menu(String id,String name,boolean isWeb){
        List<String> items=new ArrayList<>();List<Runnable> actions=new ArrayList<>();
        items.add(t("Search and filter","Buscar y filtrar","查找与筛选"));actions.add(()->filterDialog(id,isWeb));
        if(isWeb){items.add(t("Rename","Cambiar nombre","改名"));actions.add(()->web.rename(id,name));}
        // Clearing only removes this device's copy; a web device stays paired (same as the Mac and desktop apps).
        items.add(t("Clear conversation","Borrar conversación","清空记录"));actions.add(()->new AlertDialog.Builder(this).setMessage(t("Delete the messages and attachment copies on this device?","¿Borrar los mensajes y las copias de archivos de este dispositivo?","删除本机上与它的消息和附件副本？"))
            .setNegativeButton(android.R.string.cancel,null).setPositiveButton(t("Clear","Borrar","清空"),(d,k)->{
                if(isWeb){web.clear(id);return;}
                link.chats.clear(id);link.chats.remember(id,null);draw();}).show());
        items.add(t("Delete device","Eliminar dispositivo","删除设备"));
        actions.add(()->{
            if(isWeb){web.confirmDelete(id,name,()->{chatPeer=null;draw();});return;}
            String delete=t("Delete device","Eliminar dispositivo","删除设备");
            new AlertDialog.Builder(this).setTitle(t("Delete this device?","¿Eliminar este dispositivo?","删除这台设备？"))
                .setMessage(name+"\n\n"+t("The conversation and attachment copies for this device are deleted from this device. If it is nearby with Arcus open, it appears again when it is discovered.",
                    "Se borrarán de este dispositivo la conversación y las copias de archivos. Si está cerca con Arcus abierto, volverá a aparecer cuando se detecte.",
                    "将删除本机上与这台设备的聊天记录和附件副本。如果它就在附近并打开着 Arcus，被重新发现后会再次出现。"))
                .setNegativeButton(android.R.string.cancel,null)
                .setPositiveButton(delete,(a,x)->new AlertDialog.Builder(this).setTitle(t("Delete permanently?","¿Eliminar definitivamente?","确定永久删除？"))
                    .setMessage(t("This can't be undone.","Esta acción no se puede deshacer.","此操作无法撤销。"))
                    .setNegativeButton(android.R.string.cancel,null)
                    .setPositiveButton(delete,(c,y)->{link.chats.clear(id);chatPeer=null;draw();}).show()).show();
        });
        new AlertDialog.Builder(this).setTitle(name).setItems(items.toArray(new String[0]),(d,k)->actions.get(k).run()).show();
    }
}
