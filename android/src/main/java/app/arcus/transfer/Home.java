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
    @Override public void onCreate(Bundle b){super.onCreate(b);link=Link.get(this);web=new WebDevices(this);
        if(b!=null){settings=b.getBoolean("settings");target=b.getString("peer");String f=b.getString("export");if(f!=null)exporting=new File(link.inbox,f);}
        draw();
    }
    @Override public void onSaveInstanceState(Bundle b){super.onSaveInstanceState(b);b.putBoolean("settings",settings);b.putString("peer",target);if(exporting!=null)b.putString("export",exporting.getName());}
    @Override protected void onStart(){super.onStart();Notify.reset(this);web.start();clipboard().addPrimaryClipChangedListener(clipListener);link.ui=this;link.jobs.execute(link::start);draw();}
    @Override protected void onStop(){super.onStop();web.stop();clipboard().removePrimaryClipChangedListener(clipListener);if(link.ui==this)link.ui=null;if(offerDialog!=null)offerDialog.cancel();link.jobs.execute(link::idle);}
    @Override public void onConfigurationChanged(Configuration c){super.onConfigurationChanged(c);draw();}
    @Override protected void onDestroy(){web.close();super.onDestroy();}
    @Override public void onBackPressed(){if(settings){settings=false;draw();}else super.onBackPressed();}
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
        scroll=new ScrollView(this);int w=Math.min(getResources().getDisplayMetrics().widthPixels,dp(720));
        outer.addView(scroll,new FrameLayout.LayoutParams(w,-1,Gravity.CENTER_HORIZONTAL));page=column();pad(page,20,16);scroll.addView(page);setContentView(outer);
        String title=settings?t("Settings","Ajustes","设置"):link.prefs.getString("alias",Build.MODEL);
        TextView header=label(title,27,ink);header.setTypeface(null,Typeface.BOLD);add(header,0);
        if(settings)settingsPage();else homePage();
        shownDeadline=Reception.deadline;if(scrollY>0)scroll.post(()->scroll.scrollTo(0,scrollY));
    }
    void homePage(){
        LinearLayout actions=row();iconAt(actions,icon(R.drawable.arcus_action_settings,t("Settings","Ajustes","设置"),()->{settings=true;draw();}));
        grow(actions,new View(this));iconAt(actions,icon(dark?R.drawable.arcus_action_light:R.drawable.arcus_action_dark,t("Change theme","Cambiar tema","切换主题"),()->{link.prefs.edit().putBoolean("dark",!dark).apply();draw();}));add(actions,16);
        heading(t("Nearby devices","Dispositivos cercanos","附近的设备"));
        if(link.peers.isEmpty()&&web.isEmpty())add(label(t("Looking on Wi-Fi…","Buscando en la red Wi-Fi…","正在 Wi-Fi 中寻找设备…"),15,muted),10);
        for(Map.Entry<String,Link.Peer> e:new TreeMap<>(link.peers).entrySet()){
            Link.Peer peer=e.getValue();LinearLayout c=card(),r=row();c.addView(r);
            ImageView glyph=new ImageView(this);glyph.setImageResource(peer.icon);glyph.setColorFilter(accent);r.addView(glyph,dp(32),dp(32));
            LinearLayout name=column();pad(name,10,0);name.addView(label(peer.name,17,ink));name.addView(label(t("● Online","● En línea","● 在线"),13,muted));grow(r,name);
            iconAt(r,icon(R.drawable.arcus_action_send,t("Send files","Enviar archivos","发送文件"),()->chooseFiles(e.getKey())));add(c,8);
        }
        web.cards();
        LinearLayout clipboardCard = card();
        Switch clipboardToggle = new Switch(this);
        clipboardToggle.setChecked(link.prefs.getBoolean("clipboard", false));
        setting(clipboardCard, t("Sync clipboard", "Sincronizar portapapeles", "同步剪贴板"), clipboardToggle);
        clipboardToggle.setOnCheckedChangeListener((button, enabled) -> {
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
    TextView action(String name,Runnable fn){TextView v=label(name,15,accent);pad(v,10,6);v.setMinHeight(dp(44));v.setMaxLines(1);v.setEllipsize(TextUtils.TruncateAt.END);v.setOnClickListener(w->fn.run());return v;}
    void setting(LinearLayout c,String title,View control){
        LinearLayout r=row();r.setMinimumHeight(dp(48));grow(r,label(title,15,ink));r.addView(control);c.addView(r);
    }
    void settingsPage(){
        add(action("‹  "+t("Back","Volver","返回"),()->{settings=false;draw();}),8);
        add(action(t("Pair web browser","Vincular navegador","添加设备 · 配对网页版"),web::pair),8);
        LinearLayout c=card();add(c,6);c.addView(label(t("Device name","Nombre del dispositivo","设备名称"),14,muted));
        LinearLayout edit=row();EditText name=new EditText(this);name.setTextColor(ink);name.setTextSize(16);name.setSingleLine();name.setText(link.prefs.getString("alias",Build.MODEL));grow(edit,name);
        edit.addView(action(t("Save","Guardar","保存"),()->{String s=name.getText().toString().trim();if(!s.isEmpty()&&s.getBytes(java.nio.charset.StandardCharsets.UTF_8).length<=256){link.prefs.edit().putString("alias",s).apply();toast(t("Saved","Guardado","已保存"));}}));c.addView(edit);
        Switch sw=new Switch(this);sw.setChecked(link.prefs.getBoolean("auto",false));setting(c,t("Auto-save incoming files","Guardar automáticamente","自动保存收到的文件"),sw);sw.setOnCheckedChangeListener((v,b)->{link.prefs.edit().putBoolean("auto",b).apply();if(!b)stopService(new Intent(this,Reception.class));draw();});
        String tree=link.prefs.getString("tree",""),dir="Download/Arcus";
        if(!tree.isEmpty()){String path=DocumentsContract.getTreeDocumentId(Uri.parse(tree));dir=path.substring(Math.max(path.lastIndexOf('/'),path.lastIndexOf(':'))+1);}
        TextView folder=action(dir+"  ›",()->startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE),2));folder.setMaxWidth(dp(160));setting(c,t("Save folder","Carpeta de destino","保存位置"),folder);
        String[] lengths={t("10 min","10 min","10 分钟"),t("15 min","15 min","15 分钟"),t("1 h","1 h","1 小时"),t("3 h","3 h","3 小时"),t("8 h","8 h","8 小时"),t("Always","Siempre","一直开启")};
        int[] minutes={10,15,60,180,480,0};int pick=link.prefs.getInt("duration",1);
        TextView duration=action((Reception.deadline!=0?lengths[pick]:t("Choose duration","Elegir duración","选择时长"))+"  ›",()->new AlertDialog.Builder(this).setItems(lengths,(d,k)->{
            link.prefs.edit().putInt("duration",k).apply();if(Build.VERSION.SDK_INT>=33&&checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=PackageManager.PERMISSION_GRANTED)requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"},8);
            startForegroundService(new Intent(this,Reception.class).putExtra("minutes",minutes[k]));
        }).show());duration.setEnabled(sw.isChecked());duration.setAlpha(sw.isChecked()?1f:0.5f);setting(c,t("Background reception","Recepción en segundo plano","后台接收"),duration);
        if(Reception.deadline!=0)c.addView(action(t("End now","Finalizar","提前结束"),()->stopService(new Intent(this,Reception.class))));
        String[] langs={t("System","Sistema","跟随系统"),"简体中文","Español","English"},codes={"","zh","es","en"};
        setting(c,t("Language","Idioma","语言"),action(langs[Math.max(0,Arrays.asList(codes).indexOf(link.prefs.getString("lang","")))]+"  ›",()->new AlertDialog.Builder(this).setItems(langs,(d,k)->{link.prefs.edit().putString("lang",codes[k]).apply();draw();}).show()));
    }
    void chooseFiles(String fingerprint){if(link.sending){toast(t("Transfer in progress","Envío en curso","正在发送"));return;}target=fingerprint;pickerPeer=link.peers.get(fingerprint);
        startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE,true),1);}
    void exportFile(File f){exporting=f;startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT).setType("application/octet-stream").putExtra(Intent.EXTRA_TITLE,f.getName()),3);}
    @Override protected void onActivityResult(int req,int result,Intent data){super.onActivityResult(req,result,data);if(result!=RESULT_OK||data==null)return;
        if(req==1){ArrayList<Uri> list=new ArrayList<>();ClipData clip=data.getClipData();if(clip!=null)for(int i=0;i<clip.getItemCount();i++)list.add(clip.getItemAt(i).getUri());else if(data.getData()!=null)list.add(data.getData());
            Link.Peer p=target==null?null:link.peers.get(target);if(p==null)p=pickerPeer;
            if(list.size()>30)toast(t("Maximum 30 files","Máximo 30 archivos","最多选择 30 个文件"));else if(p!=null)link.send(p,list);else toast(t("Device offline","Dispositivo desconectado","设备已离线"));
        }else if(req==2&&data.getData()!=null){Uri u=data.getData();try{getContentResolver().takePersistableUriPermission(u,Intent.FLAG_GRANT_READ_URI_PERMISSION|Intent.FLAG_GRANT_WRITE_URI_PERMISSION);link.prefs.edit().putString("tree",u.toString()).apply();draw();}catch(Exception e){toast(e.toString());}}
        else if(req==3&&exporting!=null&&data.getData()!=null){File f=exporting;Uri u=data.getData();exporting=null;link.jobs.execute(()->{try{Storage.export(this,f,u);link.report(t("Saved: ","Guardado: ","已保存：")+f.getName());}catch(Exception e){link.report(e.toString());}});}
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
}
