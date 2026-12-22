package app.arcus.transfer;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;

/**
 * The body of a request sent with "Transfer-Encoding: chunked", as LocalSend uploads its files. It ends where the body
 * does, so the request must be read until -1; anything that is not exactly in that format is an error, never a guess.
 */
final class Chunked extends InputStream {
    private final InputStream in;
    /** What is left of the current chunk; -1 once the body is over. */
    private long left;
    private boolean first = true;

    Chunked(InputStream in) { this.in = in; }

    @Override public int read() throws IOException {
        byte[] one = new byte[1];
        return read(one, 0, 1) < 0 ? -1 : one[0] & 255;
    }
    @Override public int read(byte[] b, int from, int length) throws IOException {
        if (length == 0) return 0;
        if (left == 0) next();
        if (left < 0) return -1;
        int n = in.read(b, from, (int) Math.min(length, left));
        if (n < 0) throw new EOFException();
        left -= n;
        return n;
    }
    private void next() throws IOException {
        if (!first && !line(0).isEmpty()) throw new IOException("Invalid chunk");
        first = false;
        String size = line(256);
        int extension = size.indexOf(';');
        if (extension >= 0) size = size.substring(0, extension).trim();
        if (!size.matches("[0-9a-fA-F]{1,15}")) throw new IOException("Invalid chunk size");
        left = Long.parseLong(size, 16);
        if (left > 0) return;
        for (int room = 8192; ; ) { // trailers: nothing in them is of use here
            String trailer = line(room);
            if (trailer.isEmpty()) break;
            room -= trailer.length();
        }
        left = -1;
    }
    /** A line that ends in CRLF, without it, of at most that many characters. */
    private String line(int limit) throws IOException {
        StringBuilder text = new StringBuilder();
        for (int c; (c = in.read()) != '\r'; text.append((char) c)) {
            if (c < 0) throw new EOFException();
            if (c == '\n' || text.length() >= limit) throw new IOException("Invalid chunk");
        }
        if (in.read() != '\n') throw new IOException("Invalid chunk");
        return text.toString();
    }
}
