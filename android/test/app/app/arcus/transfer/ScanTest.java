package app.arcus.transfer;

import java.util.Random;

/** QR codes seen as a camera sees them: turned, tilted, small, blurred, noisy and unevenly lit. */
public class ScanTest {
    static int checks, failures;
    static final int W = 1280, H = 720;
    static void check(boolean ok, String what) { checks++; if (!ok) failures++; System.out.println((ok ? "ok   " : "FAIL ") + what); }

    /** A picture of the code: side in pixels, turn in degrees, tilt (0 is flat), blur radius, noise and shade. */
    static byte[] photo(boolean[][] m, double side, double turn, double tiltX, double tiltY, int blur, int noise, double shade, boolean darkRoom, Random random) {
        int n = m.length; double c = Math.cos(Math.toRadians(turn)), s = Math.sin(Math.toRadians(turn));
        double[] grey = new double[W * H];
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++) {
                int hits = 0;
                for (int k = 0; k < 4; k++) {
                    double px = (x + (k & 1) * .5 + .25 - W / 2.0) / side, py = (y + (k >> 1) * .5 + .25 - H / 2.0) / side;
                    double w = 1 - tiltX * px - tiltY * py, u = (px * c + py * s) / w, v = (-px * s + py * c) / w;
                    int mx = (int) Math.floor((u + .5) * n), my = (int) Math.floor((v + .5) * n);
                    double quiet = 4.0 / n;
                    boolean paper = Math.abs(u) < .5 + quiet && Math.abs(v) < .5 + quiet;
                    if (mx >= 0 && my >= 0 && mx < n && my < n ? !m[my][mx] : paper || !darkRoom && ((x / 40 + y / 60) % 3 != 0)) hits++;
                }
                grey[y * W + x] = (35 + hits / 4.0 * 185) * (1 - shade * x / W);
            }
        for (int pass = 0; pass < (blur > 0 ? 2 : 0); pass++) {
            double[] out = new double[W * H];
            int dx = pass == 0 ? 1 : W;
            for (int i = 0; i < W * H; i++) { double sum = 0; int count = 0; for (int k = -blur; k <= blur; k++) { int j = i + k * dx; if (j >= 0 && j < W * H) { sum += grey[j]; count++; } } out[i] = sum / count; }
            grey = out;
        }
        byte[] result = new byte[W * H];
        for (int i = 0; i < result.length; i++) result[i] = (byte) Math.max(0, Math.min(255, Math.round(grey[i] + random.nextGaussian() * noise)));
        return result;
    }

    public static void main(String[] args) {
        Random random = new Random(7);
        String link = "https://arcus-transfer.arcus-lqme.workers.dev/link#AbCdEfGhIjKlMnOpQr_-12";
        boolean[][] code = Qr.encode(link);
        // Text to modules and back, for every size of code, with as many wrong bytes as the correction promises.
        StringBuilder text = new StringBuilder("ñ中🙂");
        boolean all = true;
        for (int length = 1; length < 2300; length = length * 5 / 4 + 1) {
            while (text.length() < length) text.append((char) ('!' + random.nextInt(90)));
            boolean[][] m = Qr.encode(text.toString());
            all &= text.toString().equals(Qr.decode(m));
            for (int i = 0; i < m.length * m.length / 150; i++) { int x = 9 + random.nextInt(m.length - 9), y = 9 + random.nextInt(m.length - 9); m[y][x] = !m[y][x]; }
            all &= text.toString().equals(Qr.decode(m));
        }
        check(all, "every size of code, also with wrong modules");
        boolean[][] noise = new boolean[code.length][code.length]; int guessed = 0;
        for (int i = 0; i < 2000; i++) { for (boolean[] row : noise) for (int x = 0; x < row.length; x++) row[x] = random.nextBoolean(); String t = Qr.decode(noise); if (t != null && !t.isEmpty()) guessed++; }
        check(guessed == 0, "nothing is read from noise");

        int read = 0, tried = 0;
        for (int turn = 0; turn < 360; turn += 9) { tried++; if (link.equals(QrReader.read(photo(code, 380, turn, 0, 0, 1, 6, .3, turn % 2 == 0, random), W, H))) read++; else System.out.println("     not at " + turn); }
        check(read == tried, "turned every way: " + read + " of " + tried);
        for (double side : new double[]{110, 140, 200, 300, 450, 600, 640}) check(link.equals(QrReader.read(photo(code, side, 4, 0, 0, side < 150 ? 0 : 1, 6, 0, true, random), W, H)), "size " + side);
        // A picture that fails is followed by others: what counts is that most of them work.
        read = tried = 0;
        for (int i = 0; i < 120; i++) {
            tried++;
            if (link.equals(QrReader.read(photo(code, 220 + random.nextInt(200), random.nextInt(360), random.nextDouble() * .8 - .4, random.nextDouble() * .8 - .4, random.nextInt(3), random.nextInt(18), random.nextDouble() * .6, random.nextBoolean(), random), W, H))) read++;
        }
        check(read >= tried * 9 / 10, "tilted, blurred and noisy: " + read + " of " + tried);
        byte[] empty = photo(new boolean[41][41], 300, 0, 0, 0, 0, 25, .5, false, random);
        check(QrReader.read(empty, W, H) == null, "a picture without a code");
        check(QrReader.read(new byte[W * H], W, H) == null, "a black picture");
        long start = System.nanoTime(); byte[] picture = photo(code, 400, 20, .1, .1, 1, 8, .3, false, random); start = System.nanoTime();
        for (int i = 0; i < 20; i++) QrReader.read(picture, W, H);
        System.out.println("     " + (System.nanoTime() - start) / 20000000 + " ms a picture");
        System.out.println(checks + " checks, " + failures + " failures");
        System.exit(failures);
    }
}
