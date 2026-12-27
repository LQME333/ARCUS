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
    String chatPeer; EditText draftView; boolean pickConversation, exportKeep;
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
        if (link.clipboard.send(text, clip.getDescription().getTimestamp())) lastClipboard = text;
    }
    /** Unsent text of each conversation, and the one draftView belongs to. */
    final Map<String,String> drafts=new HashMap<>();String draftPeer;
    void keepDraft(){
        if(draftView==null)return;String text=draftView.getText().toString();
        if(text.isEmpty())drafts.remove(draftPeer);else drafts.put(draftPeer,text);
    }
    /** A message that could not be sent goes back to its field, unless something else has been written there. */
    void unsent(String peer,String text){
        if(isDestroyed())return;
        keepDraft();if(drafts.containsKey(peer))return;
        drafts.put(peer,text);
        if(draftView!=null&&peer.equals(draftPeer)){draftView.setText(text);draftView.setSelection(text.length());}
    }
    /** It had arrived after all: it leaves its field, or pressing Send would send it twice. */
    void arrived(String peer,String text){
        if(isDestroyed())return;
        keepDraft();if(!text.equals(drafts.get(peer)))return;
        drafts.remove(peer);
        if(draftView!=null&&peer.equals(draftPeer))draftView.setText("");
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
    /** 120 Hz while touching, scrolling or animating (see Smooth). */
    final Smooth smooth=new Smooth(this);
    @Override public boolean dispatchTouchEvent(MotionEvent e){smooth.poke();return super.dispatchTouchEvent(e);}
    @Override public void onCreate(Bundle b){super.onCreate(b);link=Link.get(this);web=link.web;web.home=this;updater=new Updater(this);askNotifications();
        getWindow().getDecorView().getViewTreeObserver().addOnScrollChangedListener(smooth::poke); // flings go on after the finger lifts
        if(b!=null){settings=b.getBoolean("settings");target=b.getString("peer");chatPeer=b.getString("chat");exportKeep=b.getBoolean("keep");String f=b.getString("export");if(f!=null)exporting=new File(f);
            ArrayList<Uri> kept=b.getParcelableArrayList("staged");if(kept!=null){staged.addAll(kept);stagedPeer=b.getString("stagedPeer");}
            shared=b.getParcelableArrayList("shared");sharedText=b.getString("sharedText");pickConversation=b.getBoolean("pick");
            Bundle texts=b.getBundle("drafts");if(texts!=null)for(String peer:texts.keySet())drafts.put(peer,texts.getString(peer));}
        else{receiveShare(getIntent());openFromNotification(getIntent());openFromLink(getIntent());}
        // No draw() here: onStart, which always follows, builds the screen (once instead of twice at launch).
    }
    @Override protected void onNewIntent(Intent i){super.onNewIntent(i);setIntent(i);receiveShare(i);openFromNotification(i);openFromLink(i);draw();}
    /** Files or text shared to Arcus from another app wait in a card on the device list until a device is chosen. */
    ArrayList<Uri> shared;String sharedText;
    void receiveShare(Intent i){
        String action=i==null?null:i.getAction();
        if(!Intent.ACTION_SEND.equals(action)&&!Intent.ACTION_SEND_MULTIPLE.equals(action))return;
        ArrayList<Uri> uris=new ArrayList<>();
        ClipData clip=i.getClipData();
        if(clip!=null)for(int k=0;k<clip.getItemCount();k++){Uri u=clip.getItemAt(k).getUri();if(shareable(u)&&!uris.contains(u))uris.add(u);}
        try{if(Intent.ACTION_SEND.equals(action)){Uri u=i.getParcelableExtra(Intent.EXTRA_STREAM);if(shareable(u)&&!uris.contains(u))uris.add(u);}
            else{ArrayList<Uri> list=i.getParcelableArrayListExtra(Intent.EXTRA_STREAM);if(list!=null)for(Uri u:list)if(shareable(u)&&!uris.contains(u))uris.add(u);}}catch(Exception ignored){}
        // Some apps share text as styled text rather than a String.
        CharSequence shareText=null;try{shareText=i.getCharSequenceExtra(Intent.EXTRA_TEXT);}catch(Exception ignored){}
        String text=shareText==null?null:shareText.toString();
        i.setAction(null); // handled once, not again when the screen is rebuilt
        if(!uris.isEmpty()){
            if(uris.size()>MAX_FILES){uris.subList(MAX_FILES,uris.size()).clear();
                new AlertDialog.Builder(this).setMessage(t("You can send up to 30 files at a time. The first 30 were kept.","Puedes enviar hasta 30 archivos a la vez. Se han conservado los 30 primeros.","每次最多发送 30 个文件，已保留前 30 个。")).setPositiveButton(android.R.string.ok,null).show();}
            shared=uris;sharedText=null;
        }else if(text!=null&&!text.trim().isEmpty()){shared=null;sharedText=text;}
        else{toast(t("Arcus can't open what was shared","Arcus no puede abrir lo que se ha compartido","Arcus 无法打开分享的内容"));return;}
        settings=false;if(!wide())chatPeer=null;
    }
    /**
     * Only content:// addresses are taken from other apps. A file:// address would be opened with Arcus's own rights,
     * so another app could make Arcus send its private files (settings, web device key) to a device.
     */
    static boolean acceptable(Uri u){return u!=null&&ContentResolver.SCHEME_CONTENT.equals(u.getScheme());}
    /** Shared from another app: never Arcus's own files, which that app could not read itself. */
    static boolean shareable(Uri u){
        if(!acceptable(u)||u.getAuthority()==null)return false;
        // "0@app.arcus.transfer.files" (a user id before the authority) reaches the same provider: compare without it.
        String a=u.getAuthority();
        return !Files.AUTHORITY.equalsIgnoreCase(a.substring(a.lastIndexOf('@')+1));
    }
    /** Opens a conversation; anything shared to Arcus goes into its tray (files) or message field (text), ready to send. */
    void openChat(String id){
        chatPeer=id;
        if(shared!=null){ArrayList<Uri> files=shared;shared=null;stage(id,files);return;}
        if(sharedText!=null){keepDraft();drafts.put(id,sharedText);if(draftView!=null&&id.equals(draftPeer))draftView.setText(sharedText);sharedText=null;}
        draw();
    }
    void sharedCard(){
        if(shared==null&&sharedText==null)return;
        LinearLayout c=card(),r=row();c.addView(r);
        r.addView(deviceTile(R.drawable.arcus_action_send,accent),dp(42),dp(42));
        LinearLayout text=column();pad(text,10,0);
        text.addView(label(t("Choose a device to send to","Elige a qué dispositivo enviarlo","选择要发送到的设备"),17,ink));
        String what=shared!=null?(shared.size()==1?t("1 file","1 archivo","1 个文件"):t(shared.size()+" files",shared.size()+" archivos",shared.size()+" 个文件")):sharedText;
        TextView detail=label(what,14,muted);detail.setMaxLines(2);detail.setEllipsize(TextUtils.TruncateAt.END);text.addView(detail);grow(r,text);
        TextView cancel=label(t("Cancel","Cancelar","取消"),15,accent);cancel.setTypeface(null,Typeface.BOLD);pad(cancel,12,10);
        cancel.setOnClickListener(v->{shared=null;sharedText=null;draw();});r.addView(cancel);
        add(c,12);
    }
    /** A message notification opens its conversation. */
    void openFromNotification(Intent i){String peer=i==null?null:i.getStringExtra("openChat");if(peer==null)return;i.removeExtra("openChat");chatPeer=peer;settings=false;link.markRead(peer);}
    /** The camera inside Arcus: reads the QR code that Arcus Web shows. */
    void scan(){startActivityForResult(new Intent(this,Scan.class),4);}
    /** The QR code of a browser, scanned with the phone's own camera (see LinkOpen). */
    void openFromLink(Intent i){String address=i==null?null:i.getStringExtra("connectLink");if(address==null)return;i.removeExtra("connectLink");web.scanned(address);}
    @Override public void onSaveInstanceState(Bundle b){super.onSaveInstanceState(b);b.putBoolean("settings",settings);b.putString("peer",target);b.putString("chat",chatPeer);b.putBoolean("keep",exportKeep);if(exporting!=null)b.putString("export",exporting.getAbsolutePath());b.putParcelableArrayList("staged",new ArrayList<>(staged));b.putString("stagedPeer",stagedPeer);if(shared!=null)b.putParcelableArrayList("shared",shared);b.putString("sharedText",sharedText);b.putBoolean("pick",pickConversation);
        // A message holds 4,096 bytes at most; much longer texts would not fit in what Android keeps for a closed screen.
        keepDraft();Bundle texts=new Bundle();for(Map.Entry<String,String> e:drafts.entrySet())if(e.getValue().length()<=8192)texts.putString(e.getKey(),e.getValue());b.putBundle("drafts",texts);}
    @Override protected void onStart(){super.onStart();
        web.home=this; // sharing to Arcus opens a second screen; when that one closes, this one is the visible one again
        Notify.reset(this);web.start();clipboard().addPrimaryClipChangedListener(clipListener);link.ui=this;link.jobs.execute(link::start);draw();updater.maybeCheck();
        String news=link.untold;if(news!=null){link.untold=null;tell(news);}
        web.offerSaved();}
    @Override protected void onResume(){super.onResume();updater.resume();}
    /** Offers newer releases from GitHub (see Updater). */
    Updater updater;
    @Override protected void onStop(){super.onStop();if(!link.background)web.stop();clipboard().removePrimaryClipChangedListener(clipListener);if(link.ui==this)link.ui=null;if(offerDialog!=null&&offerDialog.isShowing())offerDialog.cancel();Transfer.keep(this,link);link.jobs.execute(link::idle);}
    @Override public void onConfigurationChanged(Configuration c){super.onConfigurationChanged(c);smooth.reset();draw();}
    @Override protected void onDestroy(){
        if(web.home==this)web.home=null;
        // Nothing of this screen keeps running or keeps it in memory once it is gone (a theme or language change
        // from the system makes a new one).
        main.removeCallbacksAndMessages(null);thumbJobs.shutdownNow();updater.close();
        super.onDestroy();
    }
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
    /** Changes that arrive together are drawn once. */
    void refresh(){main.post(()->{if(redrawing)return;redrawing=true;main.post(this::redraw);});}
    private boolean redrawing;private long typedAt;
    private void redraw(){
        // Redrawing replaces the message field: in the middle of a word that the keyboard is still composing (Chinese
        // pinyin, for example) its raw letters were left in the field. Wait for the word, or for a pause in typing.
        if(link.ui==this&&draftView!=null&&draftView.hasFocus()&&android.os.SystemClock.uptimeMillis()-typedAt<3000
            &&android.view.inputmethod.BaseInputConnection.getComposingSpanStart(draftView.getText())>=0){main.postDelayed(this::redraw,250);return;}
        redrawing=false;
        if(link.ui==this && (!settings||Reception.deadline!=shownDeadline))draw();
    }
    /** Results are shown where the status line is not: in a conversation and in Settings. */
    void tell(String s){main.post(()->{if(!isDestroyed()&&(settings||chatPeer!=null&&!wide()))Toast.makeText(this,s,Toast.LENGTH_LONG).show();});}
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
    /** The conversation's scroll position survives redraws, so reading older messages is not interrupted. */
    ScrollView chatView;String chatShownPeer;int chatShownCount,chatScrollY;boolean chatAtBottom=true;
    void draw(){
        if(isDestroyed())return; // a late refresh for a screen that has been replaced
        int scrollY=scroll==null?0:scroll.getScrollY();
        if(chatView!=null){chatScrollY=chatView.getScrollY();chatAtBottom=!chatView.canScrollVertically(1);chatView=null;}
        if(chatPeer==null||settings)chatShownPeer=null; // reopening a conversation starts at its newest message
        dark=link.prefs.getBoolean("dark",(getResources().getConfiguration().uiMode&48)==32);
        ink=dark?0xfff6eff9:0xff281f31;accent=dark?0xffdcbef6:0xff663e89;muted=dark?0xffd4c6da:0xff615366;
        glass=dark?0xb32c2535:0xaafdfbff;well=dark?0xff453650:0xffeee4f3;
        FrameLayout outer=new FrameLayout(this);
        outer.setBackground(new GradientDrawable(GradientDrawable.Orientation.TL_BR,dark?new int[]{0xff38294d,0xff261e30,0xff3c2b25}:new int[]{0xffdfd3f6,0xfff6edf1,0xfff9e2cc}));
        getWindow().setStatusBarColor(dark?0xff38294d:0xffdfd3f6);getWindow().setNavigationBarColor(dark?0xff3c2b25:0xfff9e2cc);
        getWindow().getDecorView().setSystemUiVisibility(dark?0:View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR|View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
        keepDraft();
        boolean typing=draftView!=null&&draftView.hasFocus();
        String typedPeer=draftView==null?null:draftPeer;int cursor=draftView==null?-1:draftView.getSelectionEnd();draftView=null;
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
        if(draftView!=null){String draft=drafts.getOrDefault(draftPeer,"");draftView.setText(draft);draftView.setSelection(cursor>=0&&draftPeer.equals(typedPeer)?Math.min(cursor,draft.length()):draft.length());if(typing)draftView.requestFocus();}
        shownDeadline=Reception.deadline;ScrollView sv=scroll;if(scrollY>0&&sv!=null)sv.post(()->sv.scrollTo(0,scrollY));
    }
    void homePage(){
        LinearLayout actions=row();iconAt(actions,icon(R.drawable.arcus_action_settings,t("Settings","Ajustes","设置"),()->{settings=true;draw();}));
        grow(actions,new View(this));
        if(getPackageManager().hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)){iconAt(actions,icon(R.drawable.arcus_action_scan,t("Scan QR code","Escanear código QR","扫一扫"),this::scan));gap(actions);}
        actions.addView(webButton(),new LinearLayout.LayoutParams(-2,dp(44)));gap(actions);
        iconAt(actions,icon(dark?R.drawable.arcus_action_light:R.drawable.arcus_action_dark,t("Change theme","Cambiar tema","切换主题"),()->{link.prefs.edit().putBoolean("dark",!dark).apply();draw();}));add(actions,16);
        sharedCard();
        heading(t("Nearby devices","Dispositivos cercanos","附近的设备"));
        Map<String,String> contacts=link.chats.contacts();
        if(link.peers.isEmpty()&&web.isEmpty()&&contacts.isEmpty())add(label(t("Looking on Wi-Fi…","Buscando en la red Wi-Fi…","正在 Wi-Fi 中寻找设备…"),15,muted),10);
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
            LinearLayout name=column();pad(name,10,0);name.addView(label(w[1],17,ink));name.addView(status(web.online(w[0]),web.online(w[0])?t("Web","Web","网页"):t("Web · offline","Web · sin conexión","网页 · 离线")));grow(r,name);
            iconAt(r,icon(R.drawable.arcus_action_send,t("Send files","Enviar archivos","发送文件"),()->chooseFiles(w[0])));
            gap(r);iconAt(r,chatButton(w[0]));
            selectable(c,w[0]);add(c,8);
        }
        for(Map.Entry<String,String> e:contacts.entrySet()){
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
                c.setOnClickListener(v->openFile(f));
                c.setOnLongClickListener(v->{fileMenu(f,()->new AlertDialog.Builder(this).setMessage(f.getName()).setPositiveButton(t("Discard","Descartar","丢弃"),(d,k)->{if(f.delete())draw();}).setNegativeButton(android.R.string.cancel,null).show());return true;});}
        }
        if(!link.status.isEmpty())add(label(link.status,14,muted),14);
    }
    /** Device icon on a 42×42 rounded tile, as on the other platforms. */
    ImageView deviceTile(int res,int color){ImageView v=new ImageView(this);v.setImageResource(res);v.setColorFilter(color);v.setBackground(shape(well,12));pad(v,9,9);return v;}
    TextView action(String name,Runnable fn){TextView v=label(name,15,accent);pad(v,10,6);v.setMinHeight(dp(44));v.setMaxLines(1);v.setEllipsize(TextUtils.TruncateAt.END);v.setOnClickListener(w->fn.run());return v;}
    void setting(LinearLayout c,String title,View control){
        // Switches use the Arcus purple, like the other apps, instead of the system's default color.
        if(control instanceof Switch){Switch s=(Switch)control;int[][] states={{android.R.attr.state_checked},{}};
            s.setThumbTintList(new android.content.res.ColorStateList(states,new int[]{0xffffffff,dark?0xffd9cfe0:0xfffbf8fd}));
            s.setTrackTintList(new android.content.res.ColorStateList(states,new int[]{0xff8b5cf6,dark?0xff5b4d66:0xffd3c9db}));}
        LinearLayout r=row();r.setMinimumHeight(dp(48));grow(r,label(title,15,ink));r.addView(control);c.addView(r);
    }
    void settingsPage(){
        add(action("‹  "+t("Back","Volver","返回"),()->{settings=false;draw();}),8);
        LinearLayout c=card();add(c,6);c.addView(label(t("Device name","Nombre del dispositivo","设备名称"),14,muted));
        LinearLayout edit=row();EditText name=new EditText(this);name.setTextColor(ink);name.setTextSize(16);name.setSingleLine();name.setText(link.prefs.getString("alias",Build.MODEL));grow(edit,name);
        edit.addView(action(t("Save","Guardar","保存"),()->{String s=name.getText().toString().trim();if(!s.isEmpty()&&s.getBytes(java.nio.charset.StandardCharsets.UTF_8).length<=256){link.prefs.edit().putString("alias",s).apply();web.renameSelf(s);toast(t("Saved","Guardado","已保存"));}
            else toast(s.isEmpty()?t("Enter a name","Escribe un nombre","请输入名称"):t("That name is too long","Ese nombre es demasiado largo","名称太长"));}));c.addView(edit);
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
        Switch updates=new Switch(this);updates.setChecked(link.prefs.getBoolean("updates",true));
        updates.setOnCheckedChangeListener((v,on)->link.prefs.edit().putBoolean("updates",on).apply());
        setting(c,t("Check for updates automatically","Buscar actualizaciones automáticamente","自动检查更新"),updates);
        String version="";try{version=getPackageManager().getPackageInfo(getPackageName(),0).versionName;}catch(Exception ignored){}
        LinearLayout aboutRow=row();TextView about=label("Arcus "+version,13,muted);grow(aboutRow,about);
        aboutRow.addView(action(t("Check now","Buscar ahora","检查更新"),()->updater.check(true)));pad(aboutRow,0,10);c.addView(aboutRow);
    }
    void chooseFiles(String fingerprint){chooseFiles(fingerprint,false);}
    void chooseFiles(String fingerprint,boolean conversation){pickConversation=conversation;if(fingerprint.startsWith("web-")){target=fingerprint;
        startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE,true),1);return;}
        if(link.sending){toast(t("Transfer in progress","Envío en curso","正在发送"));return;}target=fingerprint;pickerPeer=link.peers.get(fingerprint);
        startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE,true),1);}
    void exportFile(File f){exportFile(f,false);}
    void exportFile(File f,boolean keep){
        if(exporting!=null)return; // its place is still being chosen
        exporting=f;exportKeep=keep;startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT).setType(Storage.type(f.getName())).putExtra(Intent.EXTRA_TITLE,f.getName()),3);}
    @Override protected void onActivityResult(int req,int result,Intent data){super.onActivityResult(req,result,data);
        File f=exporting;if(req==3){exporting=null;main.post(web::offerSaved);} // also when cancelled: the next one is not this one
        if(result!=RESULT_OK||data==null)return;
        if(req==4){web.scanned(data.getStringExtra("link"));return;}
        if(req==1){ArrayList<Uri> list=new ArrayList<>();ClipData clip=data.getClipData();if(clip!=null)for(int i=0;i<clip.getItemCount();i++)list.add(clip.getItemAt(i).getUri());else if(data.getData()!=null)list.add(data.getData());
            // From a conversation, chosen files wait in the tray above the message field until Send.
            list.removeIf(Objects::isNull);if(list.isEmpty())return;
            if(pickConversation&&target!=null&&target.equals(chatPeer)){stage(target,list);return;}
            if(target!=null&&target.startsWith("web-")){web.sendFiles(target,list);return;}
            Link.Peer p=target==null?null:link.peers.get(target);if(p==null)p=pickerPeer;
            if(list.size()>30)toast(t("Maximum 30 files","Máximo 30 archivos","最多选择 30 个文件"));else if(p!=null){if(!link.send(p,list,pickConversation))toast(t("Transfer in progress","Envío en curso","正在发送"));}else toast(t("Device offline","Dispositivo desconectado","设备已离线"));
        }else if(req==2&&data.getData()!=null){Uri u=data.getData();try{getContentResolver().takePersistableUriPermission(u,Intent.FLAG_GRANT_READ_URI_PERMISSION|Intent.FLAG_GRANT_WRITE_URI_PERMISSION);link.prefs.edit().putString("tree",u.toString()).apply();draw();}catch(Exception e){toast(e.toString());}}
        else if(req==3&&f!=null&&data.getData()!=null){Uri u=data.getData();boolean keep=exportKeep;link.jobs.execute(()->{try{if(keep)Storage.copyOut(this,f,u);else Storage.export(this,f,u);link.tell(t("Saved: ","Guardado: ","已保存：")+f.getName());}catch(Exception e){link.tell(t("Couldn't save: ","No se pudo guardar: ","保存失败：")+f.getName());}});}
    }
    Link.Peer pickerPeer;
    void toast(String s){Toast.makeText(this,s,Toast.LENGTH_SHORT).show();}
    void confirm(Link.Offer o){runOnUiThread(()->{
        if(o.withdrawn)return;
        if(link.ui!=this||isFinishing()){link.answer(o,false);return;}
        String first=o.files.optJSONObject(o.files.keys().next()).optString("fileName");
        offerDialog=new AlertDialog.Builder(this).setTitle(o.alias).setMessage(first+" · "+o.files.length()+t(" file(s)"," archivo(s)"," 个文件"))
            .setPositiveButton(t("Accept","Aceptar","接收"),(d,k)->link.answer(o,true)).setNegativeButton(t("Reject","Rechazar","拒绝"),(d,k)->link.answer(o,false))
            .setOnCancelListener(d->link.answer(o,false)).show();
        AlertDialog dialog=offerDialog;main.postDelayed(()->{if(dialog.isShowing())dialog.dismiss();},60000);
    });}
    /** The sender gave up before the user answered: take the question back instead of accepting nothing. */
    void withdraw(Link.Offer o){o.withdrawn=true;runOnUiThread(()->{
        if(isDestroyed()||offerDialog==null||!offerDialog.isShowing())return;
        offerDialog.dismiss();toast(t(o.alias+" cancelled the transfer",o.alias+" canceló el envío",o.alias+" 取消了传输"));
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
        card.setOnClickListener(v->openChat(id));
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
        f.addView(icon(R.drawable.arcus_action_chat,t("Chat","Chat","聊天"),()->openChat(id)),new FrameLayout.LayoutParams(dp(44),dp(44)));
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
        boolean webOnline=isWeb&&web.online(id);
        titles.addView(status(isWeb?webOnline:online,isWeb?(webOnline?t("Web device","Dispositivo web","网页设备"):t("Web · offline","Web · sin conexión","网页 · 离线")):online?t("Online","En línea","在线"):t("Offline","Sin conexión","离线")));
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
        for(List<Chats.Msg> item:Chats.items(msgs)){
            Chats.Msg m=item.get(0);boolean group=item.size()>1;
            LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(group?dp(GROUP_WIDTH):-2,-2);lp.gravity=m.out?Gravity.END:Gravity.START;lp.topMargin=dp(8);
            list.addView(group?groupCard(item,isWeb,sv):bubble(m,isWeb),lp);
        }
        col.addView(sv,new LinearLayout.LayoutParams(-1,0,1));chatView=sv;
        // Follow the newest message when the conversation opens, when the reader is already at the bottom, or after
        // sending; any other redraw (a device coming or going, transfer progress) keeps the reader's place.
        boolean samePeer=id.equals(chatShownPeer),sentNow=samePeer&&msgs.size()>chatShownCount&&!msgs.isEmpty()&&msgs.get(msgs.size()-1).out;
        // scrollTo, not fullScroll: fullScroll also moves keyboard focus to the last bubble, so after Enter the next
        // keystrokes missed the message field and a second Enter opened the last picture.
        if(!samePeer||chatAtBottom||sentNow)sv.post(()->sv.scrollTo(0,list.getBottom()));
        else{int y=chatScrollY;sv.post(()->sv.scrollTo(0,y));}
        chatShownPeer=id;chatShownCount=msgs.size();
        if(!id.equals(stagedPeer)){staged.clear();stagedPeer=id;}
        if(!staged.isEmpty())col.addView(tray(),new LinearLayout.LayoutParams(-1,-2));
        if(link.sending&&id.equals(link.sendingTo)&&!link.status.isEmpty()){TextView progress=label(link.status,12,muted);progress.setMaxLines(1);progress.setEllipsize(TextUtils.TruncateAt.MIDDLE);col.addView(progress);}
        LinearLayout composer=row();pad(composer,0,6);
        boolean canSend=online&&(isWeb||peer.chat);
        ImageButton attach=icon(R.drawable.arcus_action_send,t("Send files","Enviar archivos","发送文件"),()->chooseFiles(id,true));
        attach.setEnabled(online);attach.setAlpha(online?1f:.4f);iconAt(composer,attach);
        EditText input=new EditText(this);input.setHint(canSend?t("Message","Mensaje","输入消息"):online?t("This device can't chat; you can send it files","Este dispositivo no admite mensajes; puedes enviarle archivos","这台设备不支持聊天，可以发送文件"):t("Device is offline","El dispositivo no está conectado","设备不在线"));
        input.setEnabled(canSend);input.setTextColor(ink);input.setHintTextColor(muted);input.setBackground(shape(well,14));pad(input,14,10);input.setMaxLines(4);
        if(Build.VERSION.SDK_INT>=31&&online)input.setOnReceiveContentListener(new String[]{"image/*","video/*","audio/*","application/*","text/uri-list"},(v,payload)->{
            // Pasted photos, screenshots and files go to the tray; pasted text stays in the field.
            ClipData c=payload.getClip();ClipData rest=null;
            for(int i=0;i<c.getItemCount();i++){ClipData.Item item=c.getItemAt(i);
                if(acceptable(item.getUri()))pasteFile(id,item.getUri(),c.getDescription());
                else if(rest==null)rest=new ClipData(c.getDescription(),item);else rest.addItem(item);}
            return rest==null?null:new ContentInfo.Builder(payload).setClip(rest).build();});
        input.addTextChangedListener(new android.text.TextWatcher(){
            @Override public void beforeTextChanged(CharSequence s,int a,int b,int c){}
            @Override public void onTextChanged(CharSequence s,int a,int b,int c){}
            @Override public void afterTextChanged(android.text.Editable s){typedAt=android.os.SystemClock.uptimeMillis();}});
        draftView=input;draftPeer=id;LinearLayout.LayoutParams ip=new LinearLayout.LayoutParams(0,-2,1);ip.setMargins(dp(8),0,dp(8),0);composer.addView(input,ip);
        TextView send=label(t("Send","Enviar","发送"),15,0xffffffff);send.setTypeface(null,Typeface.BOLD);pad(send,16,10);
        GradientDrawable g=new GradientDrawable(GradientDrawable.Orientation.TL_BR,new int[]{0xffff8a3d,0xff8b5cf6});g.setCornerRadius(dp(14));send.setBackground(g);
        send.setAlpha(canSend||(online&&!staged.isEmpty())?1f:.4f);
        send.setOnClickListener(v->{
            String text=input.getText().toString().trim();
            if(online&&!staged.isEmpty()){
                ArrayList<Uri> files=new ArrayList<>(staged);
                // While another transfer runs (sending, or a file coming in) the files stay in the tray.
                if(!isWeb&&!link.send(peer,files,true)){toast(t("Transfer in progress","Envío en curso","正在发送"));return;}
                staged.clear();
                if(isWeb)web.sendFiles(id,files);
                if(text.isEmpty()||!canSend){draw();return;}
            }
            if(!canSend||text.isEmpty())return;
            if(text.getBytes(java.nio.charset.StandardCharsets.UTF_8).length>4096){toast(t("Message too long","Mensaje demasiado largo","消息太长"));return;}
            input.setText("");drafts.remove(id);
            if(isWeb)web.sendText(id,text);
            else link.talk.execute(()->{if(!link.sendChat(peer,text)){Home h=link.ui==null?this:link.ui;
                h.main.post(()->{h.toast(t("Couldn't send","No se pudo enviar","发送失败"));h.unsent(id,text);});}});
        });
        // Enter sends, like on every other Arcus. The keyboard's Enter key shows "Send"; text still wraps over up to
        // four lines. With a hardware keyboard, Shift+Enter adds a line break instead.
        input.setImeOptions(android.view.inputmethod.EditorInfo.IME_ACTION_SEND|android.view.inputmethod.EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        input.setRawInputType(android.text.InputType.TYPE_CLASS_TEXT|android.text.InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
        input.setHorizontallyScrolling(false);input.setMaxLines(4);
        input.setOnEditorActionListener((v,action,event)->{
            boolean key=event!=null&&(event.getKeyCode()==KeyEvent.KEYCODE_ENTER||event.getKeyCode()==KeyEvent.KEYCODE_NUMPAD_ENTER);
            if(action!=android.view.inputmethod.EditorInfo.IME_ACTION_SEND&&!key)return false;
            if(event==null||event.getAction()==KeyEvent.ACTION_DOWN)send.performClick();
            return true;
        });
        input.setOnKeyListener((v,code,event)->{
            if(code!=KeyEvent.KEYCODE_ENTER&&code!=KeyEvent.KEYCODE_NUMPAD_ENTER)return false;
            if(event.isShiftPressed()){
                if(event.getAction()==KeyEvent.ACTION_DOWN){int at=Math.max(0,input.getSelectionStart()),end=Math.max(0,input.getSelectionEnd());
                    input.getText().replace(Math.min(at,end),Math.max(at,end),"\n");}
                return true;
            }
            if(event.getAction()==KeyEvent.ACTION_DOWN&&event.getRepeatCount()==0)send.performClick();
            return true;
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
        if("text".equals(m.kind)){TextView tv=label(m.body,16,color);tv.setMaxWidth(dp(wide()?420:280));b.addView(tv);
            // Hold for Copy (selecting part of a long message is still possible from the Select option).
            tv.setOnLongClickListener(v->{new AlertDialog.Builder(this).setItems(new String[]{t("Copy","Copiar","复制"),t("Select text","Seleccionar texto","选择文字")},(d,k)->{
                if(k==0){clipboard().setPrimaryClip(ClipData.newPlainText("Arcus",m.body));toast(t("Copied","Copiado","已复制"));}
                else{tv.setTextIsSelectable(true);tv.setOnLongClickListener(null);}}).show();return true;});
            return b;}
        if("image".equals(m.kind)&&m.file!=null&&m.file.exists()){
            Bitmap bm=picture(m.file,dp(240));
            if(bm!=null){ImageView iv=new ImageView(this);iv.setImageBitmap(bm);iv.setAdjustViewBounds(true);iv.setMaxWidth(dp(240));iv.setMaxHeight(dp(240));b.addView(iv);}
        }
        TextView tv=label("📎 "+m.body,15,color);tv.setTypeface(null,Typeface.BOLD);tv.setMaxWidth(dp(260));b.addView(tv);
        if(m.size>0)b.addView(label(android.text.format.Formatter.formatShortFileSize(this,m.size),12,m.out?0xddffffff:muted));
        b.addView(label(isWeb?t("Tap to save","Toca para guardar","点击保存"):t("Tap to open · hold for more","Toca para abrir · mantén pulsado para más","点击打开 · 长按更多"),12,m.out?0xddffffff:muted));
        b.setOnClickListener(v->openMsg(m,isWeb));
        b.setOnLongClickListener(v->{msgMenu(m,isWeb);return true;});
        return b;
    }
    void openMsg(Chats.Msg m,boolean isWeb){
        if(isWeb)web.save(m.id,m.body);
        else if(m.file!=null&&m.file.exists())openFile(m.file);
        else toast(t("File no longer available","El archivo ya no está disponible","文件已不存在"));
    }
    void msgMenu(Chats.Msg m,boolean isWeb){
        if(isWeb){new AlertDialog.Builder(this).setTitle(m.body).setItems(new String[]{t("Save","Guardar","保存"),t("Details","Detalles","详情")},(d,k)->{if(k==0)web.save(m.id,m.body);else fileDetails(null,m);}).show();return;}
        if(m.file==null||!m.file.exists()){toast(t("File no longer available","El archivo ya no está disponible","文件已不存在"));return;}
        fileMenu(m.file,null,m);
    }
    // ---- Several files sent together: one card with four squares and the count; a tap lists them all ----
    static final int GROUP_WIDTH=278;
    final Set<String> expandedGroups=new HashSet<>();
    final java.util.concurrent.ExecutorService thumbJobs=java.util.concurrent.Executors.newSingleThreadExecutor();
    /** Pictures already made, by file and size; limited to an eighth of the app's memory, counted in bytes. */
    final android.util.LruCache<String,Bitmap> thumbs=new android.util.LruCache<String,Bitmap>((int)Math.min(Integer.MAX_VALUE,Runtime.getRuntime().maxMemory()/8)){
        @Override protected int sizeOf(String key,Bitmap value){return value.getAllocationByteCount();}
    };
    /**
     * A photo in a message bubble, no larger than it is shown and turned the way it was taken (EXIF), made once and
     * then reused: every redraw of the conversation (a device coming or going, a new message) used to decode each
     * photo again, at up to twice the size shown, on the main thread.
     */
    Bitmap picture(File f,int px){
        String key=f.getPath()+"#"+px;Bitmap hit=thumbs.get(key);if(hit!=null)return hit;
        try{
            BitmapFactory.Options o=new BitmapFactory.Options();o.inJustDecodeBounds=true;BitmapFactory.decodeFile(f.getPath(),o);
            int w=o.outWidth,h=o.outHeight;if(w<=0||h<=0)return null;
            int sample=1;while(Math.max(w,h)/(sample*2)>=px)sample*=2;
            BitmapFactory.Options real=new BitmapFactory.Options();real.inSampleSize=sample;
            Bitmap bm=BitmapFactory.decodeFile(f.getPath(),real);if(bm==null)return null;
            int degrees=0;
            try{switch(new android.media.ExifInterface(f.getPath()).getAttributeInt(android.media.ExifInterface.TAG_ORIENTATION,1)){
                case android.media.ExifInterface.ORIENTATION_ROTATE_90:degrees=90;break;
                case android.media.ExifInterface.ORIENTATION_ROTATE_180:degrees=180;break;
                case android.media.ExifInterface.ORIENTATION_ROTATE_270:degrees=270;break;
                default:break;}}catch(Exception ignored){}
            float scale=Math.min(1f,px/(float)Math.max(bm.getWidth(),bm.getHeight()));
            if(degrees!=0||scale<1f){Matrix mx=new Matrix();mx.postScale(scale,scale);mx.postRotate(degrees);
                Bitmap turned=Bitmap.createBitmap(bm,0,0,bm.getWidth(),bm.getHeight(),mx,true);if(turned!=bm)bm.recycle();bm=turned;}
            thumbs.put(key,bm);
            return bm;
        }catch(Exception|OutOfMemoryError e){return null;}
    }
    View groupCard(List<Chats.Msg> g,boolean isWeb,ScrollView scroll){
        Chats.Msg first=g.get(0);boolean out=first.out;String key=first.id;int color=out?0xffffffff:ink,sub=out?0xddffffff:muted;
        LinearLayout b=column();pad(b,10,10);
        GradientDrawable bg;
        if(out){bg=new GradientDrawable(GradientDrawable.Orientation.TL_BR,new int[]{0xffff8a3d,0xff8b5cf6});}else{bg=new GradientDrawable();bg.setColor(well);}
        bg.setCornerRadius(dp(16));b.setBackground(bg);
        LinearLayout head=column();
        LinearLayout tiles=row();
        for(int i=0;i<Math.min(4,g.size());i++){
            LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(dp(60),dp(60));if(i>0)lp.leftMargin=dp(6);
            tiles.addView(tile(g.get(i),60,i==3?g.size()-4:0,out),lp);
        }
        head.addView(tiles);
        long total=0;for(Chats.Msg m:g)total+=m.size;String bytes=android.text.format.Formatter.formatShortFileSize(this,total);int n=g.size();
        LinearLayout line=row();line.setGravity(Gravity.CENTER_VERTICAL);pad(line,2,0);
        TextView sum=label(t(n+" files · "+bytes,n+" archivos · "+bytes,n+" 个文件 · "+bytes),15,color);sum.setTypeface(null,Typeface.BOLD);grow(line,sum);
        TextView chevron=label("›",20,color);chevron.setGravity(Gravity.CENTER);line.addView(chevron,new LinearLayout.LayoutParams(dp(22),dp(22)));
        LinearLayout.LayoutParams lineLp=new LinearLayout.LayoutParams(-1,-2);lineLp.topMargin=dp(8);head.addView(line,lineLp);
        b.addView(head);
        LinearLayout rows=column();b.addView(rows,new LinearLayout.LayoutParams(-1,-2));
        Runnable fill=()->{
            if(rows.getChildCount()>0)return;
            View rule=new View(this);rule.setBackgroundColor(out?0x40ffffff:(dark?0x22ffffff:0x1a3c1e6e));
            LinearLayout.LayoutParams rp=new LinearLayout.LayoutParams(-1,dp(1));rp.setMargins(0,dp(8),0,dp(4));rows.addView(rule,rp);
            for(Chats.Msg m:g){
                LinearLayout r=row();r.setGravity(Gravity.CENTER_VERTICAL);pad(r,2,5);
                r.addView(tile(m,36,0,out),new LinearLayout.LayoutParams(dp(36),dp(36)));
                LinearLayout text=column();pad(text,9,0);
                TextView name=label(m.body,14,color);name.setSingleLine(true);name.setEllipsize(TextUtils.TruncateAt.MIDDLE);text.addView(name);
                if(m.size>0)text.addView(label(android.text.format.Formatter.formatShortFileSize(this,m.size),12,sub));
                grow(r,text);
                r.setOnClickListener(v->openMsg(m,isWeb));r.setOnLongClickListener(v->{msgMenu(m,isWeb);return true;});
                rows.addView(r,new LinearLayout.LayoutParams(-1,-2));
            }
        };
        boolean open=expandedGroups.contains(key);
        if(open)fill.run();
        rows.setVisibility(open?View.VISIBLE:View.GONE);chevron.setRotation(open?270:90);
        head.setOnClickListener(v->{
            boolean now=!expandedGroups.remove(key);if(now)expandedGroups.add(key);
            android.transition.TransitionManager.beginDelayedTransition(b,new android.transition.AutoTransition().setDuration(240).setInterpolator(new android.view.animation.DecelerateInterpolator(1.6f)));
            if(now)fill.run();
            rows.setVisibility(now?View.VISIBLE:View.GONE);
            chevron.animate().rotation(now?270:90).setDuration(260).start();
            // Bring the opened list into view (as much as fits, never past the card's top).
            if(now)b.getViewTreeObserver().addOnGlobalLayoutListener(new ViewTreeObserver.OnGlobalLayoutListener(){
                @Override public void onGlobalLayout(){b.getViewTreeObserver().removeOnGlobalLayoutListener(this);
                    int bottom=b.getBottom()+dp(10)-scroll.getHeight(),target=Math.min(b.getTop(),bottom);
                    if(target>scroll.getScrollY())scroll.smoothScrollTo(0,target);}});
        });
        head.setContentDescription(t(n+" files",n+" archivos",n+" 个文件"));
        return b;
    }
    /** A square for a file in a card: its picture (photos and videos) or its extension on the kind's color. */
    View tile(Chats.Msg m,int side,int more,boolean onGradient){
        FrameLayout cell=new FrameLayout(this);String kind=fileKind(m);
        int tint=onGradient?0x33ffffff:"pdf".equals(kind)?0x29ef4444:"document".equals(kind)?0x293b82f6:"spreadsheet".equals(kind)?0x2922c55e:"archive".equals(kind)?0x29f97316:"audio".equals(kind)?0x29a855f7:well;
        cell.setBackground(shape(tint,side>40?11:8));cell.setClipToOutline(true);
        if(("image".equals(kind)||"video".equals(kind))&&m.file!=null&&m.file.exists()){
            ImageView iv=new ImageView(this);iv.setScaleType(ImageView.ScaleType.CENTER_CROP);cell.addView(iv,new FrameLayout.LayoutParams(-1,-1));thumbInto(iv,m.file,kind,dp(side));
        }else{
            String name=m.body==null?"":m.body;int dot=name.lastIndexOf('.');String ext=dot<0?"?":name.substring(dot+1).toUpperCase(Locale.ROOT);if(ext.length()>4)ext=ext.substring(0,4);
            TextView label=label(ext,side>40?11:9,onGradient?0xffffffff:ink);label.setTypeface(null,Typeface.BOLD);label.setGravity(Gravity.CENTER);cell.addView(label,new FrameLayout.LayoutParams(-1,-1));
        }
        if(more>0){TextView plus=label("+"+more,17,0xffffffff);plus.setTypeface(null,Typeface.BOLD);plus.setGravity(Gravity.CENTER);plus.setBackgroundColor(0x80140c24);cell.addView(plus,new FrameLayout.LayoutParams(-1,-1));}
        return cell;
    }
    /** Small pictures are made off the main thread and kept, so scrolling and opening a card stay smooth. */
    void thumbInto(ImageView iv,File f,String kind,int px){
        String key=f.getPath()+"@"+px;iv.setTag(key);Bitmap hit=thumbs.get(key);
        if(hit!=null){iv.setImageBitmap(hit);return;}
        if(thumbJobs.isShutdown())return;
        thumbJobs.execute(()->{
            Bitmap bm=null;android.util.Size size=new android.util.Size(px,px);
            try{bm="video".equals(kind)?android.media.ThumbnailUtils.createVideoThumbnail(f,size,null):android.media.ThumbnailUtils.createImageThumbnail(f,size,null);}catch(Exception ignored){}
            if(bm==null)return;Bitmap done=bm;thumbs.put(key,done);
            main.post(()->{if(key.equals(iv.getTag()))iv.setImageBitmap(done);});
        });
    }
    /** Name, kind, exact size, picture size, when and with whom. */
    void fileDetails(File f,Chats.Msg m){
        List<String> lines=new ArrayList<>();
        String name=f!=null?f.getName():m.body;long n=f!=null?f.length():m.size;
        lines.add(t("Name: ","Nombre: ","名称：")+name);
        lines.add(t("Kind: ","Tipo: ","类型：")+Link.mimeFor(name));
        // Below 1,000 bytes the short form already is the exact size; digits are grouped as in Arcus's language.
        String exact=t(String.format(Locale.US,"%,d",n),String.format(Locale.forLanguageTag("es-ES"),"%,d",n),String.format(Locale.US,"%,d",n));
        if(f!=null||n>0)lines.add(t("Size: ","Tamaño: ","大小：")+android.text.format.Formatter.formatFileSize(this,n)+(n<1000?"":t(" ("+exact+" bytes)"," ("+exact+" bytes)","（"+exact+" 字节）")));
        if(f!=null&&"image".equals(Chats.kind(name))){
            BitmapFactory.Options o=new BitmapFactory.Options();o.inJustDecodeBounds=true;BitmapFactory.decodeFile(f.getPath(),o);
            if(o.outWidth>0)lines.add(t("Dimensions: ","Dimensiones: ","尺寸：")+o.outWidth+" × "+o.outHeight+t("",""," 像素"));
        }
        java.text.DateFormat format=java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.LONG,java.text.DateFormat.SHORT);
        if(m!=null){
            if(m.date>0)lines.add((m.out?t("Sent: ","Enviado: ","发送时间："):t("Received: ","Recibido: ","接收时间："))+format.format(new Date(m.date)));
            String who=peerName(m.peer!=null?m.peer:chatPeer);
            if(who!=null)lines.add((m.out?t("To: ","Para: ","发给："):t("From: ","De: ","来自："))+who);
        }else if(f!=null)lines.add(t("Modified: ","Modificado: ","修改时间：")+format.format(new Date(f.lastModified())));
        new AlertDialog.Builder(this).setTitle(t("File details","Detalles del archivo","文件详情")).setMessage(TextUtils.join("\n",lines)).setPositiveButton(android.R.string.ok,null).show();
    }
    // ---- Attachments: open, copy, save, share ----
    Uri shareable(File f){return Files.uri(this,f);}
    void openFile(File f){
        try{startActivity(new Intent(Intent.ACTION_VIEW).setDataAndType(shareable(f),Link.mimeFor(f.getName())).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION|Intent.FLAG_ACTIVITY_NEW_DOCUMENT));}
        catch(ActivityNotFoundException e){toast(t("No app can open this file; save it instead","Ninguna app puede abrir este archivo; guárdalo","没有可以打开此文件的应用，请保存后再打开"));exportFile(f,true);}
        catch(Exception e){toast(e.toString());}
    }
    void fileMenu(File f,Runnable discard){fileMenu(f,discard,null);}
    void fileMenu(File f,Runnable discard,Chats.Msg m){
        List<String> items=new ArrayList<>(Arrays.asList(t("Open","Abrir","打开"),t("Copy","Copiar","复制"),t("Save","Guardar","保存"),t("Share","Compartir","分享"),t("Details","Detalles","详情")));
        if(discard!=null)items.add(t("Discard","Descartar","丢弃"));
        new AlertDialog.Builder(this).setTitle(f.getName()).setItems(items.toArray(new String[0]),(d,k)->{
            switch(k){
                case 0:openFile(f);break;
                case 1:try{clipboard().setPrimaryClip(ClipData.newUri(getContentResolver(),f.getName(),shareable(f)));toast(t("Copied","Copiado","已复制"));}catch(Exception e){toast(e.toString());}break;
                case 2:exportFile(f,true);break;
                case 3:try{startActivity(Intent.createChooser(new Intent(Intent.ACTION_SEND).setType(Link.mimeFor(f.getName())).putExtra(Intent.EXTRA_STREAM,shareable(f))
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),f.getName())
                    // Arcus does not accept its own files from the share sheet (see shareable): do not offer itself there.
                    .putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS,new android.content.ComponentName[]{new android.content.ComponentName(this,Home.class)}));}catch(Exception e){toast(e.toString());}break;
                case 4:fileDetails(f,m);break;
                default:discard.run();
            }}).show();
    }
    // ---- Tray: files waiting to be sent from a conversation (picked or pasted), swipe sideways to see them all ----
    static final int MAX_FILES=30;
    final ArrayList<Uri> staged=new ArrayList<>();String stagedPeer;
    final Map<Uri,Object> trayFaces=new HashMap<>();
    void stage(String peer,List<Uri> uris){
        if(!peer.equals(stagedPeer)){staged.clear();stagedPeer=peer;}
        for(Uri u:uris)if(!staged.contains(u))staged.add(u);
        if(staged.size()>MAX_FILES){staged.subList(MAX_FILES,staged.size()).clear();
            new AlertDialog.Builder(this).setMessage(t("You can send up to 30 files at a time. The first 30 were kept.","Puedes enviar hasta 30 archivos a la vez. Se han conservado los 30 primeros.","每次最多发送 30 个文件，已保留前 30 个。")).setPositiveButton(android.R.string.ok,null).show();}
        draw();
    }
    /** Copies a pasted file into the cache first: the paste permission ends with this screen, the send may come later. */
    void pasteFile(String peer,Uri uri,ClipDescription description){
        link.jobs.execute(()->{try{
            String name=null;try(android.database.Cursor c=getContentResolver().query(uri,new String[]{android.provider.OpenableColumns.DISPLAY_NAME},null,null,null)){if(c!=null&&c.moveToFirst())name=c.getString(0);}catch(Exception ignored){}
            String type=getContentResolver().getType(uri);
            if(name==null||!Link.validName(name)){String ext=type==null?null:android.webkit.MimeTypeMap.getSingleton().getExtensionFromMimeType(type);
                name="Arcus "+new java.text.SimpleDateFormat("yyyy-MM-dd HH.mm.ss",Locale.ROOT).format(new Date())+(ext==null?"":"."+ext);}
            File dir=new File(new File(getCacheDir(),"pasted"),Link.id());dir.mkdirs();File copy=new File(dir,name);
            try(java.io.InputStream in=getContentResolver().openInputStream(uri);java.io.OutputStream out=new java.io.FileOutputStream(copy)){
                if(in==null)throw new java.io.IOException("unreadable");byte[] buf=new byte[65536];int n;while((n=in.read(buf))>0)out.write(buf,0,n);}
            Uri local=shareable(copy);main.post(()->stage(peer,Collections.singletonList(local)));
        }catch(Exception e){main.post(()->toast(t("Couldn't paste the file","No se pudo pegar el archivo","无法粘贴这个文件")));}});
    }
    View tray(){
        LinearLayout box=column();
        box.addView(label(t(staged.size()+" of up to 30 files — swipe to see them all",staged.size()+" de hasta 30 archivos — desliza para verlos todos","已选 "+staged.size()+" 个文件（最多 30 个）· 左右滑动查看"),12,muted));
        HorizontalScrollView hs=new HorizontalScrollView(this);hs.setHorizontalScrollBarEnabled(false);
        LinearLayout r=row();pad(r,0,4);hs.addView(r);
        for(Uri u:new ArrayList<>(staged)){
            FrameLayout cell=new FrameLayout(this);cell.setBackground(shape(well,12));cell.setClipToOutline(true);
            Object face=trayFaces.get(u);
            if(face==null){trayFaces.put(u,"");link.jobs.execute(()->{Object made=trayFace(u);main.post(()->{trayFaces.put(u,made);if(staged.contains(u))refresh();});});}
            if(face instanceof Bitmap){ImageView iv=new ImageView(this);iv.setImageBitmap((Bitmap)face);iv.setScaleType(ImageView.ScaleType.CENTER_CROP);cell.addView(iv,new FrameLayout.LayoutParams(-1,-1));}
            else{TextView name=label(face instanceof String&&!((String)face).isEmpty()?(String)face:"…",11,ink);name.setGravity(Gravity.CENTER);name.setMaxLines(3);name.setEllipsize(TextUtils.TruncateAt.MIDDLE);pad(name,6,6);cell.addView(name,new FrameLayout.LayoutParams(-1,-1));}
            TextView x=label("×",15,0xffffffff);x.setGravity(Gravity.CENTER);GradientDrawable d=new GradientDrawable();d.setShape(GradientDrawable.OVAL);d.setColor(0xb0281f31);x.setBackground(d);
            x.setContentDescription(t("Remove","Quitar","移除"));x.setOnClickListener(v->{staged.remove(u);trayFaces.remove(u);draw();});
            FrameLayout.LayoutParams xp=new FrameLayout.LayoutParams(dp(24),dp(24),Gravity.TOP|Gravity.END);xp.setMargins(0,dp(3),dp(3),0);cell.addView(x,xp);
            LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(dp(78),dp(78));lp.rightMargin=dp(8);r.addView(cell,lp);
        }
        box.addView(hs);pad(box,0,4);return box;
    }
    /** A small picture for photos and videos, otherwise the file name. */
    Object trayFace(Uri u){
        try{return getContentResolver().loadThumbnail(u,new android.util.Size(dp(78),dp(78)),null);}catch(Exception ignored){}
        String name=u.getLastPathSegment();
        try(android.database.Cursor c=getContentResolver().query(u,new String[]{android.provider.OpenableColumns.DISPLAY_NAME},null,null,null)){if(c!=null&&c.moveToFirst())name=c.getString(0);}catch(Exception ignored){}
        if(name!=null&&"image".equals(Chats.kind(name)))try{
            BitmapFactory.Options o=new BitmapFactory.Options();o.inJustDecodeBounds=true;
            try(java.io.InputStream in=getContentResolver().openInputStream(u)){BitmapFactory.decodeStream(in,null,o);}
            int sample=1;while(Math.max(o.outWidth,o.outHeight)/sample>dp(160))sample*=2;
            BitmapFactory.Options real=new BitmapFactory.Options();real.inSampleSize=sample;
            try(java.io.InputStream in=getContentResolver().openInputStream(u)){Bitmap bm=BitmapFactory.decodeStream(in,null,real);if(bm!=null)return bm;}
        }catch(Exception ignored){}
        return name==null?"":name;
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
        if("image".equals(m.kind)||e.matches("jpe?g|jpe|jfif|png|gif|webp|bmp|heic|heif|avif|tiff?"))return "image";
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
        List<Chats.Msg> all=isWeb?web.messages(id):link.chats.list(id);long bytes=0;for(Chats.Msg m:all)if(!isWeb&&!"text".equals(m.kind))bytes+=m.size; // web attachments stay on the server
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
                link.chats.clear(id);link.chats.remember(id,name);draw();}).show());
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
