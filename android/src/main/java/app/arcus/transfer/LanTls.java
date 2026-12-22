package app.arcus.transfer;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.net.HttpURLConnection;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.MessageDigest;
import java.security.Principal;
import java.security.PrivateKey;
import java.security.PublicKey;
import java.security.SecureRandom;
import java.security.Signature;
import java.security.cert.CertificateException;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.PKCS8EncodedKeySpec;
import java.util.Locale;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.KeyManager;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLEngine;
import javax.net.ssl.SSLException;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509ExtendedKeyManager;
import javax.net.ssl.X509ExtendedTrustManager;

/**
 * HTTPS to official LocalSend devices on the local network, and only to them. Their certificates are self-signed, so no
 * authority can vouch for them; instead the certificate must be the one whose SHA-256 the device announced as its
 * fingerprint. Anything else ends the connection during the handshake, before a single byte of the request is sent.
 *
 * LocalSend in turn wants a certificate from whoever connects and may recognise the device by it. Arcus makes its own
 * the first time one is needed and keeps it, with its key, in this app's private storage; nothing else ever sees it.
 */
final class LanTls {
    private final File file;
    private Identity identity;

    /** folder: private to the app and outside what the Files provider can hand out. */
    LanTls(File folder) { file = new File(folder, "lan-identity"); }

    void pin(HttpURLConnection connection, String fingerprint) throws Exception {
        SSLContext context = SSLContext.getInstance("TLS");
        context.init(new KeyManager[]{identity()}, new TrustManager[]{new Pin(fingerprint)}, new SecureRandom());
        HttpsURLConnection c = (HttpsURLConnection) connection;
        c.setSSLSocketFactory(context.getSocketFactory());
        // The address is a plain IP the certificate does not name; the pin above already decided who this is.
        c.setHostnameVerifier((host, session) -> true);
    }

    static String fingerprint(X509Certificate certificate) throws Exception {
        StringBuilder hex = new StringBuilder();
        for (byte b : MessageDigest.getInstance("SHA-256").digest(certificate.getEncoded())) hex.append(String.format(Locale.ROOT, "%02x", b));
        return hex.toString();
    }

    /** This device's key and certificate: the saved ones, or new ones when there are none or they are damaged. */
    synchronized Identity identity() throws SSLException {
        if (saved() == null) {
            try { identity = Identity.create(); } catch (Exception e) { throw new SSLException("no certificate of our own", e); }
            save(identity);
        }
        return identity;
    }
    private Identity saved() {
        if (identity == null) try (DataInputStream in = new DataInputStream(new FileInputStream(file))) {
            identity = new Identity(Link.read(in, length(in)), Link.read(in, length(in)));
        } catch (Exception missingOrDamaged) {}
        return identity;
    }
    /** Whether that is the fingerprint of this device's certificate. It does not make one: then nobody can know it. */
    synchronized boolean own(String fingerprint) {
        try { return fingerprint.length() == 64 && saved() != null && fingerprint(identity.certificate).equalsIgnoreCase(fingerprint); }
        catch (Exception e) { return false; }
    }
    private static int length(DataInputStream in) throws IOException {
        int n = in.readInt();
        if (n < 1 || n > 65536) throw new IOException("damaged");
        return n;
    }
    /** Written apart and then renamed, so it is never half there. Without room for it, it serves until Arcus closes. */
    private void save(Identity made) {
        File part = new File(file.getPath() + ".part");
        part.delete();
        try {
            if (!part.createNewFile()) return;
            part.setReadable(false, false); part.setWritable(false, false); part.setReadable(true, true); part.setWritable(true, true);
            try (FileOutputStream raw = new FileOutputStream(part); DataOutputStream out = new DataOutputStream(raw)) {
                byte[] key = made.key.getEncoded(), certificate = made.certificate.getEncoded();
                out.writeInt(key.length); out.write(key); out.writeInt(certificate.length); out.write(certificate);
                out.flush(); raw.getFD().sync();
            }
            if (part.renameTo(file)) return;
        } catch (Exception ignored) {}
        part.delete();
    }

    /** An EC P-256 key with its self-signed certificate, presented to every server this context connects to. */
    static final class Identity extends X509ExtendedKeyManager {
        private static final String ALIAS = "arcus";
        private final PrivateKey key;
        final X509Certificate certificate;

        /** Fails unless both can be read and belong together. */
        Identity(byte[] pkcs8, byte[] der) throws Exception {
            key = KeyFactory.getInstance("EC").generatePrivate(new PKCS8EncodedKeySpec(pkcs8));
            certificate = (X509Certificate) CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(der));
            byte[] sample = {1, 2, 3};
            Signature check = Signature.getInstance("SHA256withECDSA");
            check.initVerify(certificate.getPublicKey()); check.update(sample);
            if (!check.verify(sign(key, sample))) throw new IOException("damaged");
        }

        static Identity create() throws Exception {
            KeyPairGenerator generator = KeyPairGenerator.getInstance("EC");
            generator.initialize(new ECGenParameterSpec("secp256r1"), new SecureRandom());
            KeyPair pair = generator.generateKeyPair();
            return new Identity(pair.getPrivate().getEncoded(), certificate(pair.getPrivate(), pair.getPublic()));
        }

        private static byte[] sign(PrivateKey key, byte[] data) throws Exception {
            Signature signature = Signature.getInstance("SHA256withECDSA");
            signature.initSign(key); signature.update(data);
            return signature.sign();
        }

        /** X.509 v3, CN=Arcus, valid from 2020 to 2049 so that a wrong clock does not matter. */
        private static byte[] certificate(PrivateKey key, PublicKey publicKey) throws Exception {
            byte[] serial = new byte[16];
            new SecureRandom().nextBytes(serial);
            serial[0] = (byte) (serial[0] & 0x3f | 0x40); // positive, without leading zeros
            byte[] algorithm = der(0x30, new byte[]{6, 8, 0x2a, (byte) 0x86, 0x48, (byte) 0xce, 0x3d, 4, 3, 2}); // ecdsa-with-SHA256
            byte[] name = der(0x30, der(0x31, der(0x30, new byte[]{6, 3, 0x55, 4, 3}, der(0x0c, "Arcus".getBytes(StandardCharsets.US_ASCII)))));
            byte[] validity = der(0x30, der(0x17, "200101000000Z".getBytes(StandardCharsets.US_ASCII)), der(0x17, "491231235959Z".getBytes(StandardCharsets.US_ASCII)));
            byte[] content = der(0x30, der(0xa0, der(2, new byte[]{2})), der(2, serial), algorithm, name, validity, name, publicKey.getEncoded());
            return der(0x30, content, algorithm, der(3, new byte[]{0}, sign(key, content)));
        }
        /** One DER element: its tag, its length and its parts. */
        private static byte[] der(int tag, byte[]... parts) {
            ByteArrayOutputStream body = new ByteArrayOutputStream(), out = new ByteArrayOutputStream();
            for (byte[] part : parts) body.write(part, 0, part.length);
            int n = body.size();
            out.write(tag);
            if (n >= 256) { out.write(0x82); out.write(n >> 8); } else if (n >= 128) out.write(0x81);
            out.write(n);
            out.write(body.toByteArray(), 0, n);
            return out.toByteArray();
        }

        @Override public String chooseClientAlias(String[] types, Principal[] issuers, Socket socket) { return ALIAS; }
        @Override public String chooseEngineClientAlias(String[] types, Principal[] issuers, SSLEngine engine) { return ALIAS; }
        @Override public String[] getClientAliases(String type, Principal[] issuers) { return new String[]{ALIAS}; }
        @Override public X509Certificate[] getCertificateChain(String alias) { return new X509Certificate[]{certificate}; }
        @Override public PrivateKey getPrivateKey(String alias) { return key; }
        @Override public String chooseServerAlias(String type, Principal[] issuers, Socket socket) { return null; }
        @Override public String[] getServerAliases(String type, Principal[] issuers) { return null; }
    }

    private static final class Pin extends X509ExtendedTrustManager {
        private final String expected;
        Pin(String expected) { this.expected = expected; }
        private void check(X509Certificate[] chain) throws CertificateException {
            try { if (chain.length > 0 && fingerprint(chain[0]).equalsIgnoreCase(expected)) return; }
            catch (Exception e) { throw new CertificateException(e); }
            throw new CertificateException("not the announced certificate");
        }
        @Override public void checkServerTrusted(X509Certificate[] chain, String type) throws CertificateException { check(chain); }
        @Override public void checkServerTrusted(X509Certificate[] chain, String type, Socket socket) throws CertificateException { check(chain); }
        @Override public void checkServerTrusted(X509Certificate[] chain, String type, SSLEngine engine) throws CertificateException { check(chain); }
        @Override public void checkClientTrusted(X509Certificate[] chain, String type) throws CertificateException { throw new CertificateException(); }
        @Override public void checkClientTrusted(X509Certificate[] chain, String type, Socket socket) throws CertificateException { throw new CertificateException(); }
        @Override public void checkClientTrusted(X509Certificate[] chain, String type, SSLEngine engine) throws CertificateException { throw new CertificateException(); }
        @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
    }
}
