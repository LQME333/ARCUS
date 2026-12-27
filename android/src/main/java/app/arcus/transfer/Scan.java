package app.arcus.transfer;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.*;
import android.hardware.Camera;
import android.net.Uri;
import android.os.*;
import android.provider.Settings;
import android.view.*;
import android.widget.*;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/**
 * Points the camera at the QR code of Arcus Web and hands its address back to Home, which asks before connecting.
 * The pictures are only looked at in memory: nothing is saved or sent. It uses the old camera interface, which every
 * Android version still has and which needs a fraction of the code.
 */
@SuppressWarnings("deprecation")
public final class Scan extends Activity implements SurfaceHolder.Callback, Camera.PreviewCallback {
    private final Handler main=new Handler(Looper.getMainLooper());
    private HandlerThread thread;private Handler work;
    /** Only touched on the work thread, where the pictures arrive and are read, one at a time. */
    private Camera camera;private int width,height;
    private Link link;private FrameLayout screen;private SurfaceView view;private TextView hint;
    private boolean resumed,ready,asked,done;
    private String t(String en,String es,String zh){return link.tr(en,es,zh);}
    private int dp(float v){return Math.round(v*getResources().getDisplayMetrics().density);}

    @Override protected void onCreate(Bundle state){
        super.onCreate(state);link=Link.get(this);
        Window w=getWindow();w.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        w.setStatusBarColor(Color.TRANSPARENT);w.setNavigationBarColor(Color.TRANSPARENT);
        w.getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE|View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN|View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
        thread=new HandlerThread("scan");thread.start();work=new Handler(thread.getLooper());
        screen=new FrameLayout(this);screen.setBackgroundColor(Color.BLACK);
        view=new SurfaceView(this);view.getHolder().addCallback(this);
        screen.addView(view,new FrameLayout.LayoutParams(-1,-1,Gravity.CENTER));
        screen.addView(new Frame(this),new FrameLayout.LayoutParams(-1,-1));
        FrameLayout texts=new FrameLayout(this);
        TextView close=new TextView(this);close.setText(android.R.string.cancel);close.setTextColor(Color.WHITE);close.setTextSize(16);close.setTypeface(null,Typeface.BOLD);
        close.setGravity(Gravity.CENTER);close.setPadding(dp(20),0,dp(20),0);close.setMinHeight(dp(48));close.setOnClickListener(v->finish());
        texts.addView(close,new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.START));
        hint=new TextView(this);hint.setTextColor(Color.WHITE);hint.setTextSize(16);hint.setGravity(Gravity.CENTER);hint.setPadding(dp(28),dp(8),dp(28),dp(20));
        hint.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);help();
        texts.addView(hint,new FrameLayout.LayoutParams(-1,-2,Gravity.BOTTOM));
        texts.setOnApplyWindowInsetsListener((v,insets)->{v.setPadding(insets.getSystemWindowInsetLeft(),insets.getSystemWindowInsetTop(),insets.getSystemWindowInsetRight(),insets.getSystemWindowInsetBottom());return insets;});
        screen.addView(texts,new FrameLayout.LayoutParams(-1,-1));
        setContentView(screen);
        asked=state!=null&&state.getBoolean("asked");
        if(!allowed()&&!asked){asked=true;requestPermissions(new String[]{"android.permission.CAMERA"},1);}
    }
    @Override protected void onSaveInstanceState(Bundle b){super.onSaveInstanceState(b);b.putBoolean("asked",asked);}
    private final Runnable help=this::help;
    private void help(){
        hint.setText(t("Open this address in the computer's browser and put its QR code in the frame:","Abre esta dirección en el navegador del ordenador y pon su código QR en el recuadro:","在电脑浏览器打开下面的网址，把页面上的二维码放进框里：")+"\n"+WebDevices.SERVICE.substring(8));
    }
    private void say(String text){hint.setText(text);main.removeCallbacks(help);main.postDelayed(help,4000);}

    // ---- Permission ----------------------------------------------------------------------------------------
    private boolean allowed(){return checkSelfPermission("android.permission.CAMERA")==PackageManager.PERMISSION_GRANTED;}
    @Override public void onRequestPermissionsResult(int request,String[] names,int[] results){
        if(allowed()){start();return;}
        if(results.length==0)return; // interrupted, not refused
        new AlertDialog.Builder(this).setMessage(t("To scan a QR code, Arcus needs to use the camera. You can allow it in the system settings. You can also type the 8-digit code in the page instead.",
                "Para escanear un código QR, Arcus necesita usar la cámara. Puedes permitirlo en los ajustes del sistema. También puedes escribir en la página el código de 8 cifras.",
                "扫码需要使用相机，可以在系统设置里允许。不想允许的话，也可以在网页上输入 8 位配对码。"))
            .setNegativeButton(android.R.string.cancel,(d,i)->finish()).setOnCancelListener(d->finish())
            .setPositiveButton(t("Settings","Ajustes","去设置"),(d,i)->{
                try{startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,Uri.fromParts("package",getPackageName(),null)));}catch(Exception ignored){}
                finish();
            }).show();
    }

    // ---- Camera --------------------------------------------------------------------------------------------
    @Override protected void onResume(){super.onResume();resumed=true;start();}
    @Override protected void onPause(){resumed=false;stop();super.onPause();}
    @Override protected void onDestroy(){main.removeCallbacksAndMessages(null);thread.quitSafely();super.onDestroy();}
    @Override public void surfaceCreated(SurfaceHolder holder){}
    @Override public void surfaceChanged(SurfaceHolder holder,int format,int w,int h){ready=true;start();}
    @Override public void surfaceDestroyed(SurfaceHolder holder){ready=false;stop();}

    private void start(){
        if(!resumed||!ready||done||!allowed())return;
        int turned=getWindowManager().getDefaultDisplay().getRotation()*90;
        work.post(()->{
            if(camera!=null)return;
            try{
                int id=0;Camera.CameraInfo info=new Camera.CameraInfo();
                for(int i=Camera.getNumberOfCameras()-1;i>=0;i--){Camera.getCameraInfo(i,info);if(info.facing==Camera.CameraInfo.CAMERA_FACING_BACK)id=i;}
                Camera.getCameraInfo(id,info);
                camera=Camera.open(id);
                Camera.Parameters p=camera.getParameters();
                Camera.Size size=choose(p.getSupportedPreviewSizes());width=size.width;height=size.height;
                p.setPreviewSize(width,height);p.setPreviewFormat(ImageFormat.NV21);
                List<String> modes=p.getSupportedFocusModes();
                for(String mode:new String[]{Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE,Camera.Parameters.FOCUS_MODE_CONTINUOUS_VIDEO})if(modes!=null&&modes.contains(mode)){p.setFocusMode(mode);break;}
                camera.setParameters(p);
                int angle=info.facing==Camera.CameraInfo.CAMERA_FACING_BACK?(info.orientation-turned+360)%360:(720-info.orientation-turned)%360;
                camera.setDisplayOrientation(angle);
                camera.setPreviewDisplay(view.getHolder());
                for(int i=0;i<2;i++)camera.addCallbackBuffer(new byte[width*height*3/2]);
                camera.setPreviewCallbackWithBuffer(this);
                camera.startPreview();
                boolean upright=angle%180!=0;int w=upright?height:width,h=upright?width:height;
                main.post(()->fill(w,h));
            }catch(Exception e){
                android.util.Log.w("ArcusScan","camera: "+e);close();
                main.post(()->{if(!isDestroyed())hint.setText(t("The camera cannot be used right now. Another app may be using it.","Ahora no se puede usar la cámara. Puede que la esté usando otra aplicación.","现在无法使用相机，可能正被其他应用占用。"));});
            }
        });
    }
    /** The smallest one with enough detail; more pixels only make reading slower. */
    private static Camera.Size choose(List<Camera.Size> sizes){
        Camera.Size best=null;
        for(Camera.Size s:sizes){
            if(best==null){best=s;continue;}
            boolean enough=Math.min(s.width,s.height)>=720,had=Math.min(best.width,best.height)>=720;
            int area=s.width*s.height,before=best.width*best.height;
            if(enough!=had?enough:enough?area<before:area>before)best=s;
        }
        return best;
    }
    /** The picture covers the screen without being stretched. */
    private void fill(int w,int h){
        if(isDestroyed()||screen.getWidth()==0)return;
        float scale=Math.max(screen.getWidth()/(float)w,screen.getHeight()/(float)h);
        view.setLayoutParams(new FrameLayout.LayoutParams(Math.round(w*scale),Math.round(h*scale),Gravity.CENTER));
    }
    private void close(){
        if(camera==null)return;
        try{camera.setPreviewCallbackWithBuffer(null);camera.stopPreview();}catch(Exception ignored){}
        camera.release();camera=null;
    }
    /** Waits a moment: the surface must not go away while the camera still draws on it. */
    private void stop(){
        CountDownLatch closed=new CountDownLatch(1);
        if(!work.post(()->{close();closed.countDown();}))return;
        try{closed.await(1500,TimeUnit.MILLISECONDS);}catch(InterruptedException e){Thread.currentThread().interrupt();}
    }
    @Override public void onPreviewFrame(byte[] data,Camera from){
        if(data==null||camera!=from)return;
        String text=null;
        try{text=QrReader.read(data,width,height);}catch(RuntimeException e){android.util.Log.w("ArcusScan","picture: "+e);}
        if(text!=null){String found=text;main.post(()->found(found));}
        from.addCallbackBuffer(data);
    }
    private void found(String text){
        if(done||!resumed)return;
        if(WebDevices.linkIn(text)!=null){
            done=true;screen.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY);
            setResult(RESULT_OK,new Intent().putExtra("link",text));finish();
        }else if(text.startsWith(WebDevices.SERVICE+"/#pair="))
            say(t("This code is for a phone without Arcus. To connect a computer, open Arcus Web in its browser and scan the code of that page.","Este código es para un móvil sin Arcus. Para conectar un ordenador, abre Arcus Web en su navegador y escanea el código de esa página.","这个码是给没有 Arcus 的手机用的。要连接电脑，请在电脑浏览器打开 Arcus 网页版，扫那个页面上的二维码。"));
        else say(t("This is not a QR code of Arcus Web.","Este código QR no es de Arcus Web.","这不是 Arcus 网页版的二维码。"));
    }

    /** Darkens all but a rounded square in the middle. The code may be anywhere: the square only helps to aim. */
    private static final class Frame extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
        Frame(Context c){super(c);}
        @Override protected void onDraw(Canvas canvas){
            float density=getResources().getDisplayMetrics().density,side=Math.min(getWidth()*.72f,getHeight()*.52f),round=24*density;
            float x=(getWidth()-side)/2,y=(getHeight()-side)*.42f;
            RectF square=new RectF(x,y,x+side,y+side);
            Path outside=new Path();outside.setFillType(Path.FillType.EVEN_ODD);outside.addRect(0,0,getWidth(),getHeight(),Path.Direction.CW);outside.addRoundRect(square,round,round,Path.Direction.CW);
            paint.setStyle(Paint.Style.FILL);paint.setColor(0x99000000);canvas.drawPath(outside,paint);
            paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(3*density);paint.setColor(0xffffffff);canvas.drawRoundRect(square,round,round,paint);
        }
    }
}
