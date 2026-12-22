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
 * A test build has another signature: Android never installs a release over it, so Arcus says so before downloading.
 */
final class Updater {
    private static final String API = "https://api.github.com/repos/LQME333/ARCUS/releases/latest";
    private static final String APK = "Arcus-Android.apk";
    private static final long DAY = 86400000L;
    /** SHA-256 of the certificate that signs every published APK (public: apksigner verify --print-certs). */
    static final String RELEASE_CERT = "1d61e3b677453a545431e3514e1fc7925be30e7759aad722e763be525630286c";
    private final Home home;
    private final SharedPreferences prefs;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    /** A download is running (its dialog is open), or a check the user asked for has not answered yet. */
    private boolean busy, checking;

    static final class Info { String version, apk, sums; }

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

    /** Certificate digests of a package: the one it is signed with first, then (after a key rotation) the ones it replaced. */
    private static java.util.List<String> certificates(android.content.pm.PackageInfo p) {
        java.util.List<String> all = new java.util.ArrayList<>();
        android.content.pm.SigningInfo info = p == null ? null : p.signingInfo;
        if (info == null) return all;
        android.content.pm.Signature[] now = info.getApkContentsSigners(), before = info.hasMultipleSigners() ? null : info.getSigningCertificateHistory();
        for (android.content.pm.Signature[] group : new android.content.pm.Signature[][] {now, before})
            for (int i = 0; group != null && i < group.length; i++) try {
                String digest = hex(MessageDigest.getInstance("SHA-256").digest(group[i].toByteArray()));
                if (!all.contains(digest)) all.add(digest);
            } catch (Exception ignored) {}
        return all;
    }
    /** Whether Android can install a package signed with `update` over one signed with `installed`. Unknown counts as yes: Android decides. */
    static boolean canReplace(java.util.List<String> installed, java.util.List<String> update) {
        return installed.isEmpty() || update.isEmpty() || update.contains(installed.get(0));
    }
    private java.util.List<String> own() {
        try {
            return certificates(home.getPackageManager().getPackageInfo(home.getPackageName(), android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES));
        } catch (Exception e) { return new java.util.ArrayList<>(); }
    }
    /** The published APK cannot replace this copy: it is a test build. (Test releases are checked once downloaded.) */
    private boolean testBuild() {
        return API.equals(api()) && !canReplace(own(), java.util.Collections.singletonList(RELEASE_CERT));
    }
    private static String hex(byte[] bytes) {
        StringBuilder text = new StringBuilder();for (byte x : bytes) text.append(String.format(Locale.ROOT, "%02x", x));
        return text.toString();
    }

    /** Automatic check: at most once a day, and never for a version the user skipped. */
    void maybeCheck() {
        if (!prefs.getBoolean("updates", true) || System.currentTimeMillis() - prefs.getLong("updateChecked", 0) < DAY) return;
        check(false);
    }

    void check(boolean manual) {
        if (manual) {
            // Where GitHub is slow or blocked the answer can take a while: say that it is checking, once.
            if (checking) return;
            checking = true;
            home.toast(home.t("Checking for updates…", "Buscando actualizaciones…", "正在检查更新…"));
        }
        prefs.edit().putLong("updateChecked", System.currentTimeMillis()).apply();
        if (io.isShutdown()) return;
        io.execute(() -> {
            try {
                JSONObject release = new JSONObject(new String(get(api()), StandardCharsets.UTF_8));
                Info info = new Info();
                info.version = release.optString("tag_name").replaceFirst("^[vV]", "");
                JSONArray assets = release.optJSONArray("assets");
                for (int i = 0; assets != null && i < assets.length(); i++) {
                    JSONObject a = assets.getJSONObject(i);String url = a.optString("browser_download_url");
                    if (!trusted(url)) continue;
                    if (APK.equals(a.optString("name"))) info.apk = url;
                    if ("SHA256SUMS".equals(a.optString("name"))) info.sums = url;
                }
                boolean available = newer(info.version, current());
                // A release whose files are still being uploaded is not "up to date".
                if (available && (info.apk == null || info.sums == null)) throw new Exception("no files yet");
                // Nothing newer: the APK of an update already installed is no longer needed.
                if (!available) delete(new File(home.getCacheDir(), "update"));
                boolean offer = available && (manual || !info.version.equals(prefs.getString("skipVersion", "")));
                main.post(() -> {
                    if (manual) checking = false;
                    if (offer && !manual) offerWhenFree(info); else if (offer) offer(info); else if (manual) home.toast(home.t("Arcus is up to date", "Arcus está actualizado", "已是最新版本"));
                });
            } catch (Exception e) {
                // Offline or GitHub unreachable: try again in an hour (when Arcus is opened), not tomorrow.
                prefs.edit().putLong("updateChecked", System.currentTimeMillis() - DAY + 3600000L).apply();
                if (manual) main.post(() -> { checking = false; home.toast(home.t("Couldn't check for updates; try again later", "No se pudo buscar actualizaciones; inténtalo más tarde", "检查更新失败，请稍后再试")); });
            }
        });
    }

    /** Another signature: explains why Android would refuse this version, and that uninstalling is not the way. */
    private void explain(Info info) {
        if (home.isFinishing() || home.isDestroyed()) return;
        prefs.edit().putString("skipVersion", info.version).apply(); // the automatic check says it once per version
        new AlertDialog.Builder(home)
            .setTitle(home.t("Arcus " + info.version + " can't be installed over this copy", "Arcus " + info.version + " no se puede instalar sobre esta copia", "新版本 " + info.version + " 不能直接安装"))
            .setMessage(home.t("This is a test build of Arcus. It is signed with a different key than the official version, so Android won't replace one with the other.\n\nDon't uninstall Arcus to update it: that deletes your chats and settings. Ask whoever gave you this build for a newer one; installing it keeps your data.",
                "Esta es una versión de prueba de Arcus. Está firmada con una clave distinta de la oficial y Android no permite sustituir una por otra.\n\nNo desinstales Arcus para actualizarlo: se borrarían los chats y los ajustes. Pide una versión más reciente a quien te dio esta; al instalarla se conservan tus datos.",
                "这台设备上的 Arcus 是测试版，签名和正式版不同，安卓不允许两者互相覆盖。\n\n请不要为了更新而卸载 Arcus，那样会删除聊天记录和设置。请向提供测试版的人索取新的安装包，直接安装即可保留数据。"))
            .setPositiveButton(android.R.string.ok, null)
            .show();
    }

    /** The automatic notice must not cover the question about incoming files, which expires after a minute. */
    private void offerWhenFree(Info info) {
        if (home.isFinishing() || home.isDestroyed()) return;
        if (home.offerDialog != null && home.offerDialog.isShowing()) main.postDelayed(() -> offerWhenFree(info), 1000);
        else offer(info);
    }

    private void offer(Info info) {
        if (home.isFinishing() || home.isDestroyed()) return;
        if (testBuild()) { explain(info);return; }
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

    /**
     * Called when Arcus comes back to the front: opens the installer's confirmation if it was ready while Arcus was
     * hidden, or finishes an update that was waiting for "install unknown apps". That one is kept on disk because
     * Android may end Arcus when the permission changes.
     */
    void resume() {
        Intent confirm = pendingConfirm;
        if (confirm != null) { pendingConfirm = null;confirm(home, confirm);return; }
        String saved = prefs.getString("updateWaiting", null);
        if (saved == null) return;
        try {
            JSONObject w = new JSONObject(saved);
            if (Math.abs(System.currentTimeMillis() - w.optLong("at")) < 600000L) {
                if (!home.getPackageManager().canRequestPackageInstalls()) return;
                Info info = new Info();info.version = w.getString("version");info.apk = w.getString("apk");info.sums = w.getString("sums");
                prefs.edit().remove("updateWaiting").apply();
                if (newer(info.version, current()) && trusted(info.apk) && trusted(info.sums)) install(info);
                return;
            }
        } catch (Exception ignored) {}
        prefs.edit().remove("updateWaiting").apply();
    }

    private void install(Info info) {
        if (busy || io.isShutdown()) return;
        if (!home.getPackageManager().canRequestPackageInstalls()) {
            // Android asks once whether Arcus may install apps; the update continues when the user comes back.
            try {
                prefs.edit().putString("updateWaiting", new JSONObject().put("version", info.version).put("apk", info.apk).put("sums", info.sums)
                    .put("at", System.currentTimeMillis()).toString()).commit();
            } catch (org.json.JSONException ignored) {}
            home.toast(home.t("Allow Arcus to install apps, then come back", "Permite que Arcus instale apps y vuelve", "请允许 Arcus 安装应用，然后返回"));
            try { home.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + home.getPackageName()))); } catch (Exception ignored) {}
            return;
        }
        busy = true;
        ProgressBar bar = new ProgressBar(home, null, android.R.attr.progressBarStyleHorizontal);bar.setMax(1000);bar.setIndeterminate(true);
        TextView note = new TextView(home);note.setText(home.t("Downloading…", "Descargando…", "正在下载…"));
        LinearLayout box = new LinearLayout(home);box.setOrientation(LinearLayout.VERTICAL);int pad = home.dp(22);box.setPadding(pad, pad / 2, pad, 0);box.addView(note);box.addView(bar);
        // Where GitHub downloads are slow or blocked the download can crawl for a long time: Cancel always ends it.
        java.util.concurrent.atomic.AtomicBoolean cancelled = new java.util.concurrent.atomic.AtomicBoolean();
        AlertDialog dialog = new AlertDialog.Builder(home).setTitle(home.t("Updating Arcus", "Actualizando Arcus", "正在更新 Arcus")).setView(box).setCancelable(false)
            .setNegativeButton(android.R.string.cancel, (d, k) -> { cancelled.set(true); busy = false; })
            .show();
        io.execute(() -> {
            try {
                String sums = new String(get(info.sums), StandardCharsets.UTF_8), expected = null;
                for (String line : sums.split("\n")) if (line.trim().endsWith(" " + APK)) expected = line.trim().split("\\s+")[0].toLowerCase(Locale.ROOT);
                if (expected == null) throw new Exception("no checksum");
                File dir = new File(home.getCacheDir(), "update");
                delete(dir); // an earlier or unfinished download
                dir.mkdirs();
                File file = new File(dir, "Arcus-" + info.version + ".apk");
                MessageDigest sha = MessageDigest.getInstance("SHA-256");
                if (cancelled.get()) return;
                HttpURLConnection c = open(info.apk);
                long total = c.getContentLengthLong(), done = 0;
                int shown = -1;
                try (InputStream in = c.getInputStream(); OutputStream out = new FileOutputStream(file)) {
                    byte[] b = new byte[65536];int n;
                    while ((n = in.read(b)) > 0) {
                        if (cancelled.get()) break;
                        out.write(b, 0, n);sha.update(b, 0, n);done += n;
                        int p = total > 0 ? (int) (done * 1000 / total) : -1;
                        if (p > shown) { shown = p;main.post(() -> { bar.setIndeterminate(false);bar.setProgress(p); }); }
                    }
                } finally { c.disconnect(); }
                if (cancelled.get()) { file.delete();return; }
                if (!hex(sha.digest()).equals(expected)) { file.delete();throw new Corrupt(); }
                // Android would refuse it after every download: say why instead of opening its installer.
                if (!canReplace(own(), certificates(home.getPackageManager().getPackageArchiveInfo(file.getPath(), android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES)))) {
                    file.delete();
                    main.post(() -> { busy = false;dismiss(dialog);explain(info); });
                    return;
                }
                // Installing restarts Arcus: let a running transfer finish first.
                if (home.link.transferring()) main.post(() -> note.setText(home.t("Waiting for the current transfer to finish…", "Esperando a que termine la transferencia…", "正在等待当前传输完成…")));
                while (home.link.transferring() && !cancelled.get()) Thread.sleep(500);
                if (cancelled.get()) { file.delete();return; }
                session(file);
                main.post(() -> { busy = false;dismiss(dialog); });
            } catch (Exception e) {
                if (cancelled.get()) return; // the user already closed the dialog
                boolean corrupt = e instanceof Corrupt;
                main.post(() -> {
                    busy = false;dismiss(dialog);
                    home.toast(corrupt ? home.t("The download was incomplete; try again", "La descarga llegó incompleta; inténtalo de nuevo", "下载的文件不完整，请重试")
                        : home.t("Couldn't download the update; try again later", "No se pudo descargar la actualización; inténtalo más tarde", "下载更新失败，请稍后再试"));
                });
            }
        });
    }

    private static final class Corrupt extends Exception {}

    private static final String STATUS = "app.arcus.transfer.UPDATE_STATUS";
    /** Proves that a status broadcast comes from our own installer session: before Android 13 any app could send one. */
    private static final String NONCE = java.util.UUID.randomUUID().toString();
    private static boolean listening;
    /** The installer's confirmation, ready while Arcus was in the background (Android does not let it open then). */
    private static volatile Intent pendingConfirm;
    /** The attempt in progress: answers about earlier ones are ignored. */
    private static volatile int session;
    /**
     * Opens the confirmation on top of Arcus's own screen. In a task of its own it could land on the installer page of
     * an earlier update, which closes at once: the download ended and nothing seemed to happen (seen on ColorOS).
     */
    private static void confirm(Home screen, Intent confirm) {
        try { screen.startActivity(confirm); } catch (Exception e) { screen.toast(failure(Link.get(screen), -1)); }
    }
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
        // Confirmations of earlier attempts that were never answered: they would only pile up.
        for (android.content.pm.PackageInstaller.SessionInfo old : installer.getMySessions())
            try { installer.abandonSession(old.getSessionId()); } catch (RuntimeException ignored) {}
        int id = installer.createSession(params);
        session = id;
        try (android.content.pm.PackageInstaller.Session session = installer.openSession(id)) {
            try (InputStream in = new java.io.FileInputStream(file); OutputStream out = session.openWrite("arcus.apk", 0, file.length())) {
                byte[] b = new byte[65536];int n;
                while ((n = in.read(b)) > 0) out.write(b, 0, n);
                session.fsync(out);
            }
            listen(home.getApplicationContext());
            Intent status = new Intent(STATUS).setPackage(home.getPackageName()).putExtra("nonce", NONCE);
            int flags = android.app.PendingIntent.FLAG_UPDATE_CURRENT | (Build.VERSION.SDK_INT >= 31 ? android.app.PendingIntent.FLAG_MUTABLE : 0);
            session.commit(android.app.PendingIntent.getBroadcast(home, id, status, flags).getIntentSender());
        } catch (Exception e) {
            try { installer.abandonSession(id); } catch (RuntimeException ignored) {} // keeps no half-written copy
            throw e;
        }
    }
    /** Why Android refused, in words that say what to do. */
    private static String failure(Link l, int code) {
        switch (code) {
            case android.content.pm.PackageInstaller.STATUS_FAILURE_STORAGE:
                return l.tr("Not enough space to install the update", "No hay espacio suficiente para instalar la actualización", "存储空间不足，无法安装更新");
            case android.content.pm.PackageInstaller.STATUS_FAILURE_CONFLICT:
                return l.tr("The update has a different signature, so Android can't install it. Don't uninstall Arcus: that deletes your chats",
                    "La actualización tiene otra firma y Android no puede instalarla. No desinstales Arcus: se borrarían los chats", "新版本的签名不同，安卓无法安装。请不要卸载 Arcus，否则聊天记录会被删除");
            case android.content.pm.PackageInstaller.STATUS_FAILURE_BLOCKED:
                return l.tr("This device blocked the installation; check its security settings", "El dispositivo ha bloqueado la instalación; revisa los ajustes de seguridad", "系统阻止了安装，请检查手机的安全设置");
            default:
                return l.tr("The update could not be installed", "No se pudo instalar la actualización", "更新安装失败");
        }
    }
    /** The installer reports back here: it needs the user's confirmation, or it failed. On success Arcus is replaced. */
    /** One receiver for the whole process (on the application context, so it never holds a closed screen). */
    private static synchronized void listen(android.content.Context app) {
        if (listening) return;
        listening = true;
        android.content.BroadcastReceiver receiver = new android.content.BroadcastReceiver() {
            @Override public void onReceive(android.content.Context c, Intent intent) {
                if (!NONCE.equals(intent.getStringExtra("nonce"))) return;
                int code = intent.getIntExtra(android.content.pm.PackageInstaller.EXTRA_STATUS, android.content.pm.PackageInstaller.STATUS_FAILURE);
                if (intent.getIntExtra(android.content.pm.PackageInstaller.EXTRA_SESSION_ID, session) != session) return;
                pendingConfirm = null;
                if (code == android.content.pm.PackageInstaller.STATUS_PENDING_USER_ACTION) {
                    Intent confirm = Build.VERSION.SDK_INT >= 33 ? intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent.class) : intent.getParcelableExtra(Intent.EXTRA_INTENT);
                    if (confirm == null) return;
                    // The installer's confirmation screen needs no access to Arcus's files: never pass any on.
                    confirm.setFlags(confirm.getFlags() & ~(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                        | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION | Intent.FLAG_GRANT_PREFIX_URI_PERMISSION));
                    Home screen = Link.get(c).ui;
                    if (screen == null) pendingConfirm = confirm;else confirm(screen, confirm);
                } else if (code != android.content.pm.PackageInstaller.STATUS_SUCCESS && code != android.content.pm.PackageInstaller.STATUS_FAILURE_ABORTED) {
                    Link l = Link.get(c);
                    android.widget.Toast.makeText(c, failure(l, code), android.widget.Toast.LENGTH_LONG).show();
                }
            }
        };
        android.content.IntentFilter filter = new android.content.IntentFilter(STATUS);
        app.registerReceiver(receiver, filter, Build.VERSION.SDK_INT >= 33 ? android.content.Context.RECEIVER_NOT_EXPORTED : 0);
    }

    /** The screen closed: no new checks or downloads from it (one already running finishes in the background). */
    void close() { io.shutdown(); }

    /** Dismisses a dialog of a screen that may have been closed meanwhile (for example by a system theme change). */
    private void dismiss(AlertDialog dialog) {
        if (home.isDestroyed() || !dialog.isShowing()) return;
        try { dialog.dismiss(); } catch (RuntimeException ignored) {}
    }

    private static void delete(File f) {
        File[] children = f.listFiles();
        if (children != null) for (File c : children) delete(c);
        f.delete();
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
