package app.arcus.transfer;

import android.app.AlertDialog;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.ApplicationInfo;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Update check against GitHub Releases. Once a day (or when asked from Settings) it reads the latest release; when
 * it is newer than this copy it offers: update now, remind me later (tomorrow) or skip this version. "Update now"
 * downloads Arcus-Android.apk, checks it against the release's SHA256SUMS and opens Android's installer. The APK is
 * signed with the same key as every release, so Android installs it as an update and keeps all of Arcus's data.
 */
final class Updater {
    private static final String API = "https://api.github.com/repos/LQME333/ARCUS/releases/latest";
    private static final String APK = "Arcus-Android.apk";
    private static final long DAY = 86400000L;
    private final Home home;
    private final SharedPreferences prefs;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private Info pending, waitingForPermission;
    private boolean busy;

    static final class Info { String version, page, apk, sums; }

    Updater(Home home) { this.home = home; this.prefs = home.link.prefs; }

    /** True when version a is newer than version b ("1.0.10" > "1.0.9"). */
    static boolean newer(String a, String b) {
        String[] x = a.replaceFirst("^[vV]", "").split("\\."), y = b.replaceFirst("^[vV]", "").split("\\.");
        for (int i = 0; i < Math.max(Math.max(x.length, y.length), 3); i++) {
            int p = i < x.length ? number(x[i]) : 0, q = i < y.length ? number(y[i]) : 0;
            if (p != q) return p > q;
        }
        return false;
    }
    private static int number(String s) { try { return Integer.parseInt(s.replaceAll("\\D.*", "")); } catch (Exception e) { return 0; } }

    private String current() {
        try { return home.getPackageManager().getPackageInfo(home.getPackageName(), 0).versionName; } catch (Exception e) { return "0"; }
    }
    /** Test builds may point at another address (files/update-url.txt); release builds always ask GitHub. */
    private String api() {
        if ((home.getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            File f = new File(home.getFilesDir(), "update-url.txt");
            if (f.exists()) try { return new String(read(new java.io.FileInputStream(f)), StandardCharsets.UTF_8).trim(); } catch (Exception ignored) {}
        }
        return API;
    }
    private boolean trusted(String url) {
        if (!API.equals(api())) return true;
        try { URL u = new URL(url); return "https".equals(u.getProtocol()) && "github.com".equals(u.getHost()); } catch (Exception e) { return false; }
    }

    /** Automatic check: at most once a day, and never for a version the user skipped. */
    void maybeCheck() {
        if (!prefs.getBoolean("updates", true) || System.currentTimeMillis() - prefs.getLong("updateChecked", 0) < DAY) return;
        check(false);
    }

    void check(boolean manual) {
        prefs.edit().putLong("updateChecked", System.currentTimeMillis()).apply();
        io.execute(() -> {
            try {
                JSONObject release = new JSONObject(new String(get(api()), StandardCharsets.UTF_8));
                Info info = new Info();
                info.version = release.optString("tag_name").replaceFirst("^[vV]", "");
                info.page = release.optString("html_url");
                JSONArray assets = release.optJSONArray("assets");
                for (int i = 0; assets != null && i < assets.length(); i++) {
                    JSONObject a = assets.getJSONObject(i);String url = a.optString("browser_download_url");
                    if (!trusted(url)) continue;
                    if (APK.equals(a.optString("name"))) info.apk = url;
                    if ("SHA256SUMS".equals(a.optString("name"))) info.sums = url;
                }
                boolean offer = info.apk != null && info.sums != null && newer(info.version, current())
                    && (manual || !info.version.equals(prefs.getString("skipVersion", "")));
                main.post(() -> { if (offer) offer(info); else if (manual) home.toast(home.t("Arcus is up to date", "Arcus está actualizado", "已是最新版本")); });
            } catch (Exception e) {
                if (manual) main.post(() -> home.toast(home.t("Couldn't check for updates; try again later", "No se pudo buscar actualizaciones; inténtalo más tarde", "检查更新失败，请稍后再试")));
            }
        });
    }

    private void offer(Info info) {
        if (home.isFinishing() || home.isDestroyed()) return;
        pending = info;
        new AlertDialog.Builder(home)
            .setTitle(home.t("Arcus " + info.version + " is available", "Arcus " + info.version + " disponible", "有新版本 " + info.version))
            .setMessage(home.t("You have " + current() + ". Updating keeps your chats, settings and received files.",
                "Tienes la versión " + current() + ". Al actualizar se conservan los chats, los ajustes y los archivos recibidos.",
                "当前版本 " + current() + "。更新后聊天记录、设置和收到的文件都会保留。"))
            .setPositiveButton(home.t("Update now", "Actualizar", "立即更新"), (d, k) -> install(info))
            .setNeutralButton(home.t("Remind me later", "Más tarde", "稍后提醒"), null)
            .setNegativeButton(home.t("Skip this version", "Omitir esta versión", "跳过这个版本"), (d, k) -> prefs.edit().putString("skipVersion", info.version).apply())
            .show();
    }

    /** Called when Arcus comes back to the front: finishes an update that was waiting for "install unknown apps". */
    void resume() {
        Info info = waitingForPermission;
        if (info != null && Build.VERSION.SDK_INT >= 26 && home.getPackageManager().canRequestPackageInstalls()) { waitingForPermission = null; install(info); }
    }

    private void install(Info info) {
        if (busy) return;
        if (Build.VERSION.SDK_INT >= 26 && !home.getPackageManager().canRequestPackageInstalls()) {
            // Android asks once whether Arcus may install apps; the update continues when the user comes back.
            waitingForPermission = info;
            home.toast(home.t("Allow Arcus to install apps, then come back", "Permite que Arcus instale apps y vuelve", "请允许 Arcus 安装应用，然后返回"));
            try { home.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + home.getPackageName()))); } catch (Exception ignored) {}
            return;
        }
        busy = true;
        ProgressBar bar = new ProgressBar(home, null, android.R.attr.progressBarStyleHorizontal);bar.setMax(1000);bar.setIndeterminate(true);
        TextView note = new TextView(home);note.setText(home.t("Downloading…", "Descargando…", "正在下载…"));
        LinearLayout box = new LinearLayout(home);box.setOrientation(LinearLayout.VERTICAL);int pad = home.dp(22);box.setPadding(pad, pad / 2, pad, 0);box.addView(note);box.addView(bar);
        AlertDialog dialog = new AlertDialog.Builder(home).setTitle(home.t("Updating Arcus", "Actualizando Arcus", "正在更新 Arcus")).setView(box).setCancelable(false).show();
        io.execute(() -> {
            try {
                String sums = new String(get(info.sums), StandardCharsets.UTF_8), expected = null;
                for (String line : sums.split("\n")) if (line.trim().endsWith(" " + APK)) expected = line.trim().split("\\s+")[0].toLowerCase(Locale.ROOT);
                if (expected == null) throw new Exception("no checksum");
                File dir = new File(home.getCacheDir(), "update");dir.mkdirs();
                File file = new File(dir, "Arcus-" + info.version + ".apk");
                MessageDigest sha = MessageDigest.getInstance("SHA-256");
                HttpURLConnection c = open(info.apk);
                long total = c.getContentLengthLong(), done = 0;
                try (InputStream in = c.getInputStream(); OutputStream out = new FileOutputStream(file)) {
                    byte[] b = new byte[65536];int n;
                    while ((n = in.read(b)) > 0) {
                        out.write(b, 0, n);sha.update(b, 0, n);done += n;
                        if (total > 0) { int p = (int) (done * 1000 / total);main.post(() -> { bar.setIndeterminate(false);bar.setProgress(p); }); }
                    }
                } finally { c.disconnect(); }
                StringBuilder hex = new StringBuilder();for (byte x : sha.digest()) hex.append(String.format(Locale.ROOT, "%02x", x));
                if (!hex.toString().equals(expected)) { file.delete();throw new SecurityException("checksum"); }
                session(file);
                main.post(() -> { busy = false;dialog.dismiss(); });
            } catch (Exception e) {
                boolean corrupt = e instanceof SecurityException;
                main.post(() -> {
                    busy = false;dialog.dismiss();
                    home.toast(corrupt ? home.t("The download was incomplete; try again", "La descarga llegó incompleta; inténtalo de nuevo", "下载的文件不完整，请重试")
                        : home.t("Couldn't download the update; try again later", "No se pudo descargar la actualización; inténtalo más tarde", "下载更新失败，请稍后再试"));
                });
            }
        });
    }

    private static final String STATUS = "app.arcus.transfer.UPDATE_STATUS";
    private boolean listening;
    /**
     * Hands the verified APK to Android's installer in a session: the system asks the user to confirm the update and
     * then replaces Arcus, keeping its data. (Opening the file with ACTION_VIEW failed on ColorOS, whose installer
     * could not read the copy it made.)
     */
    private void session(File file) throws Exception {
        android.content.pm.PackageInstaller installer = home.getPackageManager().getPackageInstaller();
        android.content.pm.PackageInstaller.SessionParams params =
            new android.content.pm.PackageInstaller.SessionParams(android.content.pm.PackageInstaller.SessionParams.MODE_FULL_INSTALL);
        params.setAppPackageName(home.getPackageName());
        params.setSize(file.length());
        int id = installer.createSession(params);
        try (android.content.pm.PackageInstaller.Session session = installer.openSession(id)) {
            try (InputStream in = new java.io.FileInputStream(file); OutputStream out = session.openWrite("arcus.apk", 0, file.length())) {
                byte[] b = new byte[65536];int n;
                while ((n = in.read(b)) > 0) out.write(b, 0, n);
                session.fsync(out);
            }
            main.post(this::listen);
            Intent status = new Intent(STATUS).setPackage(home.getPackageName());
            int flags = android.app.PendingIntent.FLAG_UPDATE_CURRENT | (Build.VERSION.SDK_INT >= 31 ? android.app.PendingIntent.FLAG_MUTABLE : 0);
            session.commit(android.app.PendingIntent.getBroadcast(home, id, status, flags).getIntentSender());
        }
    }
    /** The installer reports back here: it needs the user's confirmation, or it failed. On success Arcus is replaced. */
    private void listen() {
        if (listening) return;
        listening = true;
        android.content.BroadcastReceiver receiver = new android.content.BroadcastReceiver() {
            @Override public void onReceive(android.content.Context c, Intent intent) {
                int code = intent.getIntExtra(android.content.pm.PackageInstaller.EXTRA_STATUS, android.content.pm.PackageInstaller.STATUS_FAILURE);
                if (code == android.content.pm.PackageInstaller.STATUS_PENDING_USER_ACTION) {
                    Intent confirm = Build.VERSION.SDK_INT >= 33 ? intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent.class) : intent.getParcelableExtra(Intent.EXTRA_INTENT);
                    if (confirm != null) try { home.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); } catch (Exception ignored) {}
                } else if (code != android.content.pm.PackageInstaller.STATUS_SUCCESS && code != android.content.pm.PackageInstaller.STATUS_FAILURE_ABORTED) {
                    home.toast(home.t("The update could not be installed", "No se pudo instalar la actualización", "更新安装失败"));
                }
            }
        };
        android.content.IntentFilter filter = new android.content.IntentFilter(STATUS);
        if (Build.VERSION.SDK_INT >= 33) home.getApplicationContext().registerReceiver(receiver, filter, android.content.Context.RECEIVER_NOT_EXPORTED);
        else home.getApplicationContext().registerReceiver(receiver, filter);
    }

    private static HttpURLConnection open(String url) throws Exception {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(15000);c.setReadTimeout(30000);c.setInstanceFollowRedirects(true);
        c.setRequestProperty("User-Agent", "Arcus-Updater");c.setRequestProperty("Accept", "application/vnd.github+json");
        if (c.getResponseCode() / 100 != 2) { int code = c.getResponseCode();c.disconnect();throw new Exception("HTTP " + code); }
        return c;
    }
    private static byte[] get(String url) throws Exception {
        HttpURLConnection c = open(url);
        try (InputStream in = c.getInputStream()) { return read(in); } finally { c.disconnect(); }
    }
    private static byte[] read(InputStream in) throws Exception {
        ByteArrayOutputStream out = new ByteArrayOutputStream();byte[] b = new byte[8192];int n;
        while ((n = in.read(b)) > 0) out.write(b, 0, n);
        return out.toByteArray();
    }
}
