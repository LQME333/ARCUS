package app.arcus.transfer;

import java.nio.charset.StandardCharsets;
import java.util.Arrays;

/**
 * A small QR code encoder (byte mode, error correction level M, versions 1–40), so the web pairing link can be
 * shown as a QR code without a library, and the way back for what QrReader finds in a picture. modules()[y][x] is
 * true for a dark module. Follows ISO/IEC 18004.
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

    /** Only the fixed patterns of a version, to know which modules hold data. */
    private Qr(int version) {
        size = version * 4 + 17;
        modules = new boolean[size][size];
        function = new boolean[size][size];
        drawFunctionPatterns(version);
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

    // ---- Reading -------------------------------------------------------------------------------------------
    /**
     * The text of a QR code from its modules, with up to 15 % of them wrong. Null if it cannot be read, and an empty
     * text for a code of a kind Arcus never makes (another error correction level or encoding).
     */
    static String decode(boolean[][] read) {
        int size = read.length, version = (size - 17) / 4;
        if (version < 1 || version > 40 || size != version * 4 + 17) return null;
        // Both copies of the format must be the same: together they tell the mask with several modules wrong.
        int first = 0, second = 0;
        for (int i = 0; i <= 5; i++) first |= at(read, 8, i) << i;
        first |= at(read, 8, 7) << 6 | at(read, 8, 8) << 7 | at(read, 7, 8) << 8;
        for (int i = 9; i < 15; i++) first |= at(read, 14 - i, 8) << i;
        for (int i = 0; i < 8; i++) second |= at(read, size - 1 - i, 8) << i;
        for (int i = 8; i < 15; i++) second |= at(read, 8, size - 15 + i) << i;
        int format = -1, lowest = 7;
        for (int data = 0; data < 32; data++) {
            int rem = data;
            for (int i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
            int bits = (data << 10 | rem) ^ 0x5412, wrong = Integer.bitCount(bits ^ first) + Integer.bitCount(bits ^ second);
            if (wrong < lowest) { lowest = wrong; format = data; }
        }
        if (format < 0) return null;
        if (format >>> 3 != 0) return lowest <= 1 ? "" : null;
        Qr code = new Qr(version);
        for (int y = 0; y < size; y++) for (int x = 0; x < size; x++) if (!code.function[y][x]) code.modules[y][x] = read[y][x];
        code.applyMask(format & 7);
        byte[] data = correct(version, code.codewords(rawModules(version) / 8));
        if (data == null) return null;
        int length = version <= 9 ? data[0] << 4 & 0xF0 | data[1] >>> 4 & 15 : (data[0] << 4 & 0xF0 | data[1] >>> 4 & 15) << 8 | data[1] << 4 & 0xF0 | data[2] >>> 4 & 15;
        int start = version <= 9 ? 1 : 2;
        if ((data[0] >>> 4 & 15) != 4 || start + length >= data.length) return "";
        byte[] text = new byte[length];
        for (int i = 0; i < length; i++) text[i] = (byte) (data[start + i] << 4 | data[start + i + 1] >>> 4 & 15);
        return new String(text, StandardCharsets.UTF_8);
    }
    private static int at(boolean[][] modules, int x, int y) { return modules[y][x] ? 1 : 0; }

    /** The bytes in the order drawCodewords puts them. */
    private byte[] codewords(int count) {
        byte[] data = new byte[count];
        int i = 0;
        for (int right = size - 1; right >= 1; right -= 2) {
            if (right == 6) right = 5;
            for (int vertical = 0; vertical < size; vertical++)
                for (int j = 0; j < 2; j++) {
                    int x = right - j, y = ((right + 1) & 2) == 0 ? size - 1 - vertical : vertical;
                    if (!function[y][x] && i < count * 8) {
                        if (modules[y][x]) data[i >>> 3] |= (byte) (0x80 >>> (i & 7));
                        i++;
                    }
                }
        }
        return data;
    }
    /** Undoes interleave: the data bytes with their errors corrected, or null if there are too many. */
    private static byte[] correct(int version, byte[] raw) {
        int blocks = BLOCKS[version], eccLen = ECC_PER_BLOCK[version];
        int shortBlocks = blocks - raw.length % blocks, shortLen = raw.length / blocks;
        byte[] result = new byte[dataCodewords(version)];
        for (int j = 0, k = 0; j < blocks; j++) {
            int data = shortLen - eccLen + (j < shortBlocks ? 0 : 1);
            byte[] block = new byte[data + eccLen];
            for (int i = 0; i < data; i++) block[i] = raw[i * blocks + j - (i == shortLen - eccLen ? shortBlocks : 0)];
            int ecc = raw.length - eccLen * blocks;
            for (int i = 0; i < eccLen; i++) block[data + i] = raw[ecc + i * blocks + j];
            if (!repair(block, eccLen)) return null;
            System.arraycopy(block, 0, result, k, data);
            k += data;
        }
        return result;
    }
    /** Reed–Solomon: Berlekamp–Massey finds the locator of the errors, and Forney's formula their values. */
    private static boolean repair(byte[] block, int eccLen) {
        int[] syndromes = new int[eccLen];
        if (!syndromes(block, syndromes)) return true;
        int[] locator = new int[eccLen + 1], previous = new int[eccLen + 1];
        locator[0] = previous[0] = 1;
        int errors = 0, shift = 1, last = 1;
        for (int n = 0; n < eccLen; n++) {
            int difference = syndromes[n];
            for (int i = 1; i <= errors; i++) difference ^= multiply(locator[i], syndromes[n - i]);
            if (difference == 0) { shift++; continue; }
            int[] before = locator.clone();
            int factor = multiply(difference, inverse(last));
            for (int i = shift; i <= eccLen; i++) locator[i] ^= multiply(factor, previous[i - shift]);
            if (2 * errors <= n) { errors = n + 1 - errors; previous = before; last = difference; shift = 1; }
            else shift++;
        }
        if (2 * errors > eccLen) return false;
        int[] evaluator = new int[eccLen];
        for (int i = 0; i < eccLen; i++) for (int j = 0; j <= Math.min(i, errors); j++) evaluator[i] ^= multiply(locator[j], syndromes[i - j]);
        int found = 0;
        for (int position = 0, power = 1; position < block.length; position++, power = multiply(power, 2)) {
            int x = inverse(power), sum = 0, top = 0, slope = 0;
            for (int i = errors; i >= 0; i--) sum = multiply(sum, x) ^ locator[i];
            if (sum != 0) continue;
            for (int i = eccLen - 1; i >= 0; i--) top = multiply(top, x) ^ evaluator[i];
            for (int i = 1, xx = 1; i <= errors; i += 2, xx = multiply(xx, multiply(x, x))) slope ^= multiply(locator[i], xx);
            if (slope == 0) return false;
            block[block.length - 1 - position] ^= (byte) multiply(power, multiply(top, inverse(slope)));
            found++;
        }
        return found == errors && !syndromes(block, syndromes);
    }
    /** Whether the block has errors. */
    private static boolean syndromes(byte[] block, int[] result) {
        boolean wrong = false;
        for (int i = 0, root = 1; i < result.length; i++, root = multiply(root, 2)) {
            int sum = 0;
            for (byte b : block) sum = multiply(sum, root) ^ (b & 0xFF);
            result[i] = sum;
            wrong |= sum != 0;
        }
        return wrong;
    }
    private static int inverse(int value) {
        int result = 1;
        for (int i = 0; i < 254; i++) result = multiply(result, value); // the group has 255 elements
        return result;
    }
}
