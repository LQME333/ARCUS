package app.arcus.transfer;

import java.util.ArrayList;
import java.util.List;

/**
 * Finds a QR code in a grey picture from the camera and reads it, in any position and seen at an angle. Made for the
 * codes Arcus shows on a screen; the camera gives many pictures a second, so one that cannot be read does not matter.
 */
final class QrReader {
    /** The three large squares of a code: centre and width of one module. */
    private static final class Finder {
        double x, y, module; int seen = 1;
        Finder(double x, double y, double module) { this.x = x; this.y = y; this.module = module; }
    }

    private final int width, height;
    private final boolean[] dark;

    private QrReader(byte[] grey, int width, int height) {
        this.width = width; this.height = height;
        dark = new boolean[width * height];
        // A pixel is dark when it is clearly darker than its surroundings, so shadows and reflections do not matter.
        int[] sums = new int[(width + 1) * (height + 1)];
        for (int y = 0; y < height; y++)
            for (int x = 0, line = 0; x < width; x++) {
                line += grey[y * width + x] & 0xFF;
                sums[(y + 1) * (width + 1) + x + 1] = sums[y * (width + 1) + x + 1] + line;
            }
        int reach = Math.max(12, Math.min(width, height) / 8);
        for (int y = 0; y < height; y++) {
            int top = Math.max(0, y - reach) * (width + 1), bottom = Math.min(height, y + reach + 1) * (width + 1);
            int rows = (bottom - top) / (width + 1);
            for (int x = 0; x < width; x++) {
                int left = Math.max(0, x - reach), right = Math.min(width, x + reach + 1);
                long sum = sums[bottom + right] - sums[bottom + left] - sums[top + right] + sums[top + left];
                dark[y * width + x] = (grey[y * width + x] & 0xFF) * (long) rows * (right - left) * 100 < sum * 88;
            }
        }
    }

    /** The text of the QR code in the picture (one byte for each pixel), null if there is none, or empty if it is of a kind Arcus never makes. */
    static String read(byte[] grey, int width, int height) { return new QrReader(grey, width, height).read(); }

    private String read() {
        List<Finder> finders = finders();
        finders.sort((a, b) -> b.seen - a.seen);
        if (finders.size() > 12) finders = finders.subList(0, 12);
        List<Object[]> options = new ArrayList<>();
        for (int i = 0; i < finders.size(); i++)
            for (int j = i + 1; j < finders.size(); j++)
                for (int k = j + 1; k < finders.size(); k++) {
                    Finder[] f = corners(finders.get(i), finders.get(j), finders.get(k));
                    double oddness = oddness(f);
                    if (oddness < 1.2) options.add(new Object[]{oddness, f});
                }
        options.sort((a, b) -> Double.compare((Double) a[0], (Double) b[0]));
        String other = null;
        for (int i = 0; i < Math.min(6, options.size()); i++) {
            String text = read((Finder[]) options.get(i)[1]);
            if (text != null && !text.isEmpty()) return text;
            if (text != null) other = text;
        }
        return other;
    }

    // ---- Finding the corners -------------------------------------------------------------------------------
    private boolean dark(int x, int y) { return x >= 0 && y >= 0 && x < width && y < height && dark[y * width + x]; }

    /** Every line through the middle of a corner square crosses dark, light, dark, light and dark, 1:1:3:1:1. */
    private List<Finder> finders() {
        List<Finder> result = new ArrayList<>();
        int[] runs = new int[5];
        for (int y = 1; y < height; y += 2) {
            java.util.Arrays.fill(runs, 0);
            boolean current = false; int length = 0;
            for (int x = 0; x <= width; x++) {
                boolean now = x < width && dark[y * width + x];
                if (now == current && x < width) { length++; continue; }
                System.arraycopy(runs, 1, runs, 0, 4); runs[4] = length;
                if (current && finderLike(runs)) add(result, x, y, runs);
                current = now; length = 1;
            }
        }
        result.removeIf(f -> f.seen < 2);
        return result;
    }
    private static boolean finderLike(int[] runs) {
        int total = 0;
        for (int run : runs) { if (run == 0) return false; total += run; }
        if (total < 7) return false;
        double module = total / 7.0, slack = module * 0.6;
        return Math.abs(runs[0] - module) < slack && Math.abs(runs[1] - module) < slack && Math.abs(runs[2] - 3 * module) < 2 * slack
            && Math.abs(runs[3] - module) < slack && Math.abs(runs[4] - module) < slack;
    }
    private void add(List<Finder> result, int end, int y, int[] runs) {
        double x = end - runs[4] - runs[3] - runs[2] / 2.0;
        int total = runs[0] + runs[1] + runs[2] + runs[3] + runs[4];
        double[] down = across((int) x, y, 0, 1, total);
        if (down == null) return;
        double cy = y + down[0] + 0.5;
        double[] over = across((int) x, (int) cy, 1, 0, total);
        if (over == null) return;
        double cx = (int) x + over[0] + 0.5, module = (down[1] + over[1]) / 14;
        for (Finder f : result)
            if (Math.abs(f.x - cx) < f.module * 2 && Math.abs(f.y - cy) < f.module * 2 && Math.abs(f.module - module) < f.module * 0.5) {
                f.x = (f.x * f.seen + cx) / (f.seen + 1); f.y = (f.y * f.seen + cy) / (f.seen + 1);
                f.module = (f.module * f.seen + module) / (f.seen + 1); f.seen++;
                return;
            }
        result.add(new Finder(cx, cy, module));
    }
    /** The same five runs along a line through a dark point: how far their middle is from it, and their length. */
    private double[] across(int x, int y, int dx, int dy, int expected) {
        if (!dark(x, y)) return null;
        int[] runs = new int[5];
        int after = 0, before = 0;
        while (after <= expected && dark(x + dx * (after + 1), y + dy * (after + 1))) after++;
        while (before <= expected && dark(x - dx * (before + 1), y - dy * (before + 1))) before++;
        runs[2] = after + before + 1;
        for (int side = 1; side >= -1; side -= 2) {
            int at = side > 0 ? after + 1 : before + 1;
            for (int ring = 1; ring <= 2; ring++) {
                int start = at;
                while (at - start <= expected && inside(x + side * dx * at, y + side * dy * at) && dark(x + side * dx * at, y + side * dy * at) == (ring == 2)) at++;
                runs[2 + side * ring] = at - start;
            }
        }
        int total = runs[0] + runs[1] + runs[2] + runs[3] + runs[4];
        return finderLike(runs) && total * 2 < expected * 5 && total * 5 > expected * 2 ? new double[]{(after - before) / 2.0, total} : null;
    }
    private boolean inside(int x, int y) { return x >= 0 && y >= 0 && x < width && y < height; }

    private static double distance(Finder a, Finder b) { return Math.hypot(a.x - b.x, a.y - b.y); }

    /** In order: top left, top right, bottom left. The top left one is opposite the longest side. */
    private static Finder[] corners(Finder a, Finder b, Finder c) {
        double ab = distance(a, b), bc = distance(b, c), ac = distance(a, c);
        Finder[] f = bc >= ab && bc >= ac ? new Finder[]{a, b, c} : ac >= ab && ac >= bc ? new Finder[]{b, a, c} : new Finder[]{c, a, b};
        if ((f[1].x - f[0].x) * (f[2].y - f[0].y) - (f[1].y - f[0].y) * (f[2].x - f[0].x) < 0) { Finder swap = f[1]; f[1] = f[2]; f[2] = swap; }
        return f;
    }
    /** How far three squares are from a square code: sides, right angle and sizes. */
    private static double oddness(Finder[] f) {
        double right = distance(f[0], f[1]), down = distance(f[0], f[2]);
        double cosine = ((f[1].x - f[0].x) * (f[2].x - f[0].x) + (f[1].y - f[0].y) * (f[2].y - f[0].y)) / (right * down);
        double large = Math.max(f[0].module, Math.max(f[1].module, f[2].module)), small = Math.min(f[0].module, Math.min(f[1].module, f[2].module));
        if (Math.min(right, down) < 10 * small) return 9;
        return Math.abs(Math.log(right / down)) + Math.abs(cosine) + Math.log(large / small);
    }

    // ---- Reading the modules -------------------------------------------------------------------------------
    /** One module along the line from the middle of a corner square towards another one: its dark centre, light ring and dark ring are 3.5. */
    private double module(Finder from, Finder to) {
        double length = distance(from, to), dx = (to.x - from.x) / length, dy = (to.y - from.y) / length;
        boolean current = true; int changes = 0;
        for (double at = 0; at < length / 2; at += 0.25) {
            boolean now = dark((int) (from.x + dx * at), (int) (from.y + dy * at));
            if (now != current) { current = now; if (++changes == 3) return at / 3.5; }
        }
        return from.module;
    }
    private String read(Finder[] f) {
        double near = module(f[0], f[1]), right = module(f[1], f[0]), under = module(f[0], f[2]), down = module(f[2], f[0]);
        // Seen at an angle, the far modules look smaller; the number of modules in between follows from both sizes.
        double modules = distance(f[0], f[1]) / Math.sqrt(near * right), rows = distance(f[0], f[2]) / Math.sqrt(under * down);
        int version = (int) Math.round(((modules + rows) / 2 + 7 - 17) / 4);
        String other = null;
        for (int candidate : new int[]{version, version + 1, version - 1}) {
            if (candidate < 1 || candidate > 40) continue;
            int size = candidate * 4 + 17;
            double span = size - 7, g = (Math.sqrt(near / right) - 1) / span, h = (Math.sqrt(under / down) - 1) / span, w = 1 + (g + h) * span;
            double[] tilted = w <= .2 ? null : perspective(size, f, (f[1].x * (1 + g * span) + f[2].x * (1 + h * span) - f[0].x) / w,
                (f[1].y * (1 + g * span) + f[2].y * (1 + h * span) - f[0].y) / w, size - 3.5);
            double[] flat = perspective(size, f, f[1].x + f[2].x - f[0].x, f[1].y + f[2].y - f[0].y, size - 3.5);
            for (double[] guess : new double[][]{tilted, flat}) {
                if (guess == null) continue;
                // From version 2 on there is a small square near the fourth corner, which says exactly how the code lies.
                double[] small = candidate >= 2 ? alignment(guess, size) : null;
                for (double[] map : new double[][]{small == null ? null : perspective(size, f, small[0], small[1], size - 6.5), guess}) {
                    if (map == null) continue;
                    String text = Qr.decode(sample(map, size));
                    if (text != null && !text.isEmpty()) return text;
                    if (text != null) other = text;
                }
            }
        }
        return other;
    }
    private boolean dark(double[] map, double u, double v) {
        double w = map[6] * u + map[7] * v + 1;
        return w > 0 && dark((int) ((map[0] * u + map[1] * v + map[2]) / w), (int) ((map[3] * u + map[4] * v + map[5]) / w));
    }
    /** Looks for the small square (dark, light ring, dark ring) around the place where it should be. */
    private double[] alignment(double[] map, int size) {
        double middle = size - 6.5, reach = Math.max(4, size / 6.0), sumU = 0, sumV = 0;
        int best = 21, count = 0;
        for (double u = middle - reach; u <= middle + reach; u += .25)
            for (double v = middle - reach; v <= middle + reach; v += .25) {
                if (!dark(map, u, v)) continue;
                int right = 0;
                for (int j = -2; j <= 2; j++)
                    for (int i = -2; i <= 2; i++)
                        if (dark(map, u + i, v + j) == (Math.max(Math.abs(i), Math.abs(j)) != 1)) right++;
                if (right > best) { best = right; count = 0; sumU = sumV = 0; }
                if (right == best) { sumU += u; sumV += v; count++; }
            }
        if (count == 0) return null;
        double u = sumU / count, v = sumV / count, w = map[6] * u + map[7] * v + 1;
        return new double[]{(map[0] * u + map[1] * v + map[2]) / w, (map[3] * u + map[4] * v + map[5]) / w};
    }
    /** The map from modules to pixels given by the three corner squares and a fourth point on the diagonal: 8 equations. */
    private static double[] perspective(int size, Finder[] f, double x4, double y4, double fourth) {
        double far = size - 3.5;
        double[][] points = {{3.5, 3.5, f[0].x, f[0].y}, {far, 3.5, f[1].x, f[1].y}, {3.5, far, f[2].x, f[2].y}, {fourth, fourth, x4, y4}};
        double[][] m = new double[8][];
        for (int i = 0; i < 4; i++) {
            double u = points[i][0], v = points[i][1], x = points[i][2], y = points[i][3];
            m[2 * i] = new double[]{u, v, 1, 0, 0, 0, -u * x, -v * x, x};
            m[2 * i + 1] = new double[]{0, 0, 0, u, v, 1, -u * y, -v * y, y};
        }
        for (int c = 0; c < 8; c++) {
            int pivot = c;
            for (int r = c + 1; r < 8; r++) if (Math.abs(m[r][c]) > Math.abs(m[pivot][c])) pivot = r;
            double[] swap = m[c]; m[c] = m[pivot]; m[pivot] = swap;
            if (Math.abs(m[c][c]) < 1e-9) return null;
            for (int r = 0; r < 8; r++) {
                if (r == c) continue;
                double factor = m[r][c] / m[c][c];
                for (int k = c; k < 9; k++) m[r][k] -= factor * m[c][k];
            }
        }
        double[] result = new double[8];
        for (int i = 0; i < 8; i++) result[i] = m[i][8] / m[i][i];
        return result;
    }
    /** Each module is what most of five points around its middle say. */
    private boolean[][] sample(double[] map, int size) {
        boolean[][] result = new boolean[size][size];
        double[][] around = {{0, 0}, {-.2, -.2}, {.2, -.2}, {-.2, .2}, {.2, .2}};
        for (int y = 0; y < size; y++)
            for (int x = 0; x < size; x++) {
                int votes = 0;
                for (double[] offset : around) if (dark(map, x + .5 + offset[0], y + .5 + offset[1])) votes++;
                result[y][x] = votes >= 3;
            }
        return result;
    }
}
