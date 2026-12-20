package app.arcus.transfer;

import java.nio.charset.StandardCharsets;
import java.util.Arrays;

/**
 * A small QR code encoder (byte mode, error correction level M, versions 1–40), so the web pairing link can be
 * shown as a QR code without a library. modules()[y][x] is true for a dark module. Follows ISO/IEC 18004.
 */
final class Qr {
    private static final int[] ECC_PER_BLOCK = {-1,10,16,26,18,24,16,18,22,22,26,30,22,22,24,24,28,28,26,26,26,26,28,28,28,28,28,28,28,28,28,28,28,28,28,28,28,28,28,28,28};
    private static final int[] BLOCKS = {-1,1,1,1,2,2,4,4,4,5,5,5,8,9,9,10,10,11,13,14,16,17,17,18,20,21,23,25,26,28,29,31,33,35,37,38,40,43,45,47,49};

    private final int size;
    private final boolean[][] modules, function;

    private Qr(int version, byte[] codewords) {
        size = version * 4 + 17;
        modules = new boolean[size][size];
        function = new boolean[size][size];
        drawFunctionPatterns(version);
        drawCodewords(codewords);
        int best = 0, lowest = Integer.MAX_VALUE;
        for (int mask = 0; mask < 8; mask++) {
            applyMask(mask); drawFormat(mask);
            int penalty = penalty();
            if (penalty < lowest) { lowest = penalty; best = mask; }
            applyMask(mask); // undo
        }
        applyMask(best); drawFormat(best);
    }

    /** The modules of the QR code for text, or null if it is too long. */
    static boolean[][] encode(String text) {
        byte[] data = text.getBytes(StandardCharsets.UTF_8);
        for (int version = 1; version <= 40; version++) {
            int capacity = dataCodewords(version) * 8;
            int needed = 4 + (version <= 9 ? 8 : 16) + data.length * 8;
            if (needed > capacity) continue;
            Bits bits = new Bits(capacity);
            bits.add(4, 4); bits.add(data.length, version <= 9 ? 8 : 16);
            for (byte b : data) bits.add(b & 0xFF, 8);
            bits.add(0, Math.min(4, capacity - bits.length));
            bits.add(0, (8 - bits.length % 8) % 8);
            for (int pad = 0xEC; bits.length < capacity; pad ^= 0xEC ^ 0x11) bits.add(pad, 8);
            return new Qr(version, interleave(version, bits.bytes)).modules;
        }
        return null;
    }

    // ---- Codewords -----------------------------------------------------------------------------------------
    private static int rawModules(int version) {
        int result = (16 * version + 128) * version + 64;
        if (version >= 2) {
            int align = version / 7 + 2;
            result -= (25 * align - 10) * align - 55;
            if (version >= 7) result -= 36;
        }
        return result;
    }
    private static int dataCodewords(int version) { return rawModules(version) / 8 - ECC_PER_BLOCK[version] * BLOCKS[version]; }

    private static byte[] interleave(int version, byte[] data) {
        int blocks = BLOCKS[version], eccLen = ECC_PER_BLOCK[version], raw = rawModules(version) / 8;
        int shortBlocks = blocks - raw % blocks, shortLen = raw / blocks;
        byte[][] all = new byte[blocks][];
        byte[] divisor = divisor(eccLen);
        for (int i = 0, k = 0; i < blocks; i++) {
            byte[] chunk = Arrays.copyOfRange(data, k, k + shortLen - eccLen + (i < shortBlocks ? 0 : 1));
            k += chunk.length;
            byte[] block = Arrays.copyOf(chunk, shortLen + 1);
            byte[] ecc = remainder(chunk, divisor);
            System.arraycopy(ecc, 0, block, block.length - eccLen, eccLen);
            all[i] = block;
        }
        byte[] result = new byte[raw];
        for (int i = 0, k = 0; i < all[0].length; i++)
            for (int j = 0; j < blocks; j++)
                if (i != shortLen - eccLen || j >= shortBlocks) result[k++] = all[j][i];
        return result;
    }
    private static byte[] divisor(int degree) {
        byte[] result = new byte[degree];
        result[degree - 1] = 1;
        int root = 1;
        for (int i = 0; i < degree; i++) {
            for (int j = 0; j < degree; j++) {
                result[j] = (byte) multiply(result[j] & 0xFF, root);
                if (j + 1 < degree) result[j] ^= result[j + 1];
            }
            root = multiply(root, 0x02);
        }
        return result;
    }
    private static byte[] remainder(byte[] data, byte[] divisor) {
        byte[] result = new byte[divisor.length];
        for (byte b : data) {
            int factor = (b ^ result[0]) & 0xFF;
            System.arraycopy(result, 1, result, 0, result.length - 1);
            result[result.length - 1] = 0;
            for (int i = 0; i < result.length; i++) result[i] ^= (byte) multiply(divisor[i] & 0xFF, factor);
        }
        return result;
    }
    private static int multiply(int x, int y) {
        int z = 0;
        for (int i = 7; i >= 0; i--) { z = (z << 1) ^ ((z >>> 7) * 0x11D); z ^= ((y >>> i) & 1) * x; }
        return z;
    }

    // ---- Drawing -------------------------------------------------------------------------------------------
    private void set(int x, int y, boolean dark) { modules[y][x] = dark; function[y][x] = true; }

    private void drawFunctionPatterns(int version) {
        for (int i = 0; i < size; i++) { set(6, i, i % 2 == 0); set(i, 6, i % 2 == 0); }
        finder(3, 3); finder(size - 4, 3); finder(3, size - 4);
        int[] align = alignmentPositions(version);
        for (int i = 0; i < align.length; i++)
            for (int j = 0; j < align.length; j++) {
                if (i == 0 && j == 0 || i == 0 && j == align.length - 1 || i == align.length - 1 && j == 0) continue;
                for (int dy = -2; dy <= 2; dy++)
                    for (int dx = -2; dx <= 2; dx++) set(align[i] + dx, align[j] + dy, Math.max(Math.abs(dx), Math.abs(dy)) != 1);
            }
        drawFormat(0); // reserve the area; drawn again with the chosen mask
        if (version >= 7) {
            int rem = version;
            for (int i = 0; i < 12; i++) rem = (rem << 1) ^ ((rem >>> 11) * 0x1F25);
            int bits = version << 12 | rem;
            for (int i = 0; i < 18; i++) {
                boolean bit = ((bits >>> i) & 1) != 0;
                int a = size - 11 + i % 3, b = i / 3;
                set(a, b, bit); set(b, a, bit);
            }
        }
    }
    private void finder(int x, int y) {
        for (int dy = -4; dy <= 4; dy++)
            for (int dx = -4; dx <= 4; dx++) {
                int distance = Math.max(Math.abs(dx), Math.abs(dy)), xx = x + dx, yy = y + dy;
                if (xx >= 0 && xx < size && yy >= 0 && yy < size) set(xx, yy, distance != 2 && distance != 4);
            }
    }
    private int[] alignmentPositions(int version) {
        if (version == 1) return new int[0];
        int count = version / 7 + 2;
        int step = version == 32 ? 26 : (version * 4 + count * 2 + 1) / (count * 2 - 2) * 2;
        int[] result = new int[count];
        result[0] = 6;
        for (int i = count - 1, position = size - 7; i >= 1; i--, position -= step) result[i] = position;
        return result;
    }
    private void drawFormat(int mask) {
        int data = mask; // level M is 00
        int rem = data;
        for (int i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
        int bits = (data << 10 | rem) ^ 0x5412;
        for (int i = 0; i <= 5; i++) set(8, i, bit(bits, i));
        set(8, 7, bit(bits, 6)); set(8, 8, bit(bits, 7)); set(7, 8, bit(bits, 8));
        for (int i = 9; i < 15; i++) set(14 - i, 8, bit(bits, i));
        for (int i = 0; i < 8; i++) set(size - 1 - i, 8, bit(bits, i));
        for (int i = 8; i < 15; i++) set(8, size - 15 + i, bit(bits, i));
        set(8, size - 8, true);
    }
    private static boolean bit(int value, int i) { return ((value >>> i) & 1) != 0; }

    private void drawCodewords(byte[] data) {
        int i = 0;
        for (int right = size - 1; right >= 1; right -= 2) {
            if (right == 6) right = 5;
            for (int vertical = 0; vertical < size; vertical++)
                for (int j = 0; j < 2; j++) {
                    int x = right - j;
                    boolean upward = ((right + 1) & 2) == 0;
                    int y = upward ? size - 1 - vertical : vertical;
                    if (!function[y][x] && i < data.length * 8) {
                        modules[y][x] = bit(data[i >>> 3] & 0xFF, 7 - (i & 7));
                        i++;
                    }
                }
        }
    }
    private void applyMask(int mask) {
        for (int y = 0; y < size; y++)
            for (int x = 0; x < size; x++) {
                boolean invert;
                switch (mask) {
                    case 0: invert = (x + y) % 2 == 0; break;
                    case 1: invert = y % 2 == 0; break;
                    case 2: invert = x % 3 == 0; break;
                    case 3: invert = (x + y) % 3 == 0; break;
                    case 4: invert = (x / 3 + y / 2) % 2 == 0; break;
                    case 5: invert = x * y % 2 + x * y % 3 == 0; break;
                    case 6: invert = (x * y % 2 + x * y % 3) % 2 == 0; break;
                    default: invert = ((x + y) % 2 + x * y % 3) % 2 == 0; break;
                }
                if (invert && !function[y][x]) modules[y][x] = !modules[y][x];
            }
    }

    /** The standard penalty rules, used to pick the mask that is easiest to scan. */
    private int penalty() {
        int result = 0, dark = 0;
        for (int line = 0; line < 2; line++)
            for (int a = 0; a < size; a++) {
                int run = 1;
                for (int b = 1; b < size; b++) {
                    boolean current = line == 0 ? modules[a][b] : modules[b][a], previous = line == 0 ? modules[a][b - 1] : modules[b - 1][a];
                    if (current == previous) { run++; if (run == 5) result += 3; else if (run > 5) result++; }
                    else run = 1;
                }
                for (int b = 0; b + 10 < size; b++) {
                    boolean finderLike = true, reverse = true;
                    for (int k = 0; k < 11; k++) {
                        boolean m = line == 0 ? modules[a][b + k] : modules[b + k][a];
                        if (m != FINDER[k]) finderLike = false;
                        if (m != FINDER[10 - k]) reverse = false;
                    }
                    if (finderLike) result += 40;
                    if (reverse) result += 40;
                }
            }
        for (int y = 0; y < size; y++)
            for (int x = 0; x < size; x++) {
                if (modules[y][x]) dark++;
                if (x + 1 < size && y + 1 < size && modules[y][x] == modules[y][x + 1] && modules[y][x] == modules[y + 1][x] && modules[y][x] == modules[y + 1][x + 1]) result += 3;
            }
        int total = size * size;
        result += Math.max(0, (Math.abs(dark * 20 - total * 10) + total - 1) / total - 1) * 10;
        return result;
    }
    private static final boolean[] FINDER = {true, false, true, true, true, false, true, false, false, false, false};

    private static final class Bits {
        final byte[] bytes;
        int length;
        Bits(int capacity) { bytes = new byte[capacity / 8]; }
        void add(int value, int count) {
            for (int i = count - 1; i >= 0; i--, length++)
                if (((value >>> i) & 1) != 0) bytes[length >>> 3] |= (byte) (0x80 >>> (length & 7));
        }
    }
}
