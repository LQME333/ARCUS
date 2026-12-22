import java.io.*;
import java.util.*;
import java.util.zip.*;

/**
 * Copies android.jar with methods that return 0 or null instead of throwing "Stub!", and nothing final, so the app's own
 * compiled classes can run on a computer. Constructors do not call the one they extend: run with verification off.
 */
public class StubJar {
    private static final int FINAL = 0x10;

    public static void main(String[] args) throws Exception {
        try (ZipFile from = new ZipFile(args[0]); ZipOutputStream to = new ZipOutputStream(new FileOutputStream(args[1]))) {
            to.setLevel(1);
            for (ZipEntry e : Collections.list(from.entries())) {
                // The real org.json is on the class path; Android's here is only its outline.
                if (!e.getName().endsWith(".class") || e.getName().startsWith("org/json/")) continue;
                to.putNextEntry(new ZipEntry(e.getName()));
                try (DataInputStream in = new DataInputStream(new BufferedInputStream(from.getInputStream(e)))) { copy(in, new DataOutputStream(to)); }
                to.closeEntry();
            }
        }
    }

    /** A class file, piece by piece (JVM specification, chapter 4). */
    private static void copy(DataInputStream in, DataOutputStream out) throws IOException {
        out.writeInt(in.readInt());
        out.writeInt(in.readInt());
        int count = in.readUnsignedShort();
        out.writeShort(count);
        String[] text = new String[count];
        for (int i = 1; i < count; i++) {
            int tag = in.readUnsignedByte();
            out.writeByte(tag);
            switch (tag) {
                case 1: text[i] = in.readUTF(); out.writeUTF(text[i]); break;
                case 3: case 4: case 9: case 10: case 11: case 12: case 17: case 18: out.writeInt(in.readInt()); break;
                case 5: case 6: out.writeLong(in.readLong()); i++; break; // these take two places
                case 7: case 8: case 16: case 19: case 20: out.writeShort(in.readShort()); break;
                case 15: out.writeByte(in.readByte()); out.writeShort(in.readShort()); break;
                default: throw new IOException("Unknown constant " + tag);
            }
        }
        out.writeShort(in.readUnsignedShort() & ~FINAL);
        out.writeInt(in.readInt()); // this class and the one it extends
        int interfaces = in.readUnsignedShort();
        out.writeShort(interfaces);
        for (int i = 0; i < interfaces; i++) out.writeShort(in.readShort());
        members(in, out, text, false);
        members(in, out, text, true);
        attributes(in, out);
    }

    private static void members(DataInputStream in, DataOutputStream out, String[] text, boolean methods) throws IOException {
        int count = in.readUnsignedShort();
        out.writeShort(count);
        for (int i = 0; i < count; i++) {
            int access = in.readUnsignedShort();
            out.writeShort(methods ? access & ~FINAL : access);
            out.writeShort(in.readUnsignedShort());
            int type = in.readUnsignedShort();
            out.writeShort(type);
            if (!methods) { attributes(in, out); continue; }
            int attributes = in.readUnsignedShort();
            out.writeShort(attributes);
            for (int n = 0; n < attributes; n++) method(in, out, text, text[type]);
        }
    }

    /** One attribute of a method: its code is replaced, the rest (exceptions, generic types) stays. */
    private static void method(DataInputStream in, DataOutputStream out, String[] text, String type) throws IOException {
        int name = in.readUnsignedShort();
        byte[] old = in.readNBytes(in.readInt());
        out.writeShort(name);
        if (!text[name].equals("Code")) {
            out.writeInt(old.length);
            out.write(old);
        } else {
            byte[] body = body(type);
            out.writeInt(12 + body.length);
            out.writeShort(2); // stack
            out.writeShort(255); // locals: as many as a method can have arguments
            out.writeInt(body.length);
            out.write(body);
            out.writeInt(0); // no exception handlers, no attributes
        }
    }

    /** "return", with 0 or null of the right type. */
    private static byte[] body(String type) {
        switch (type.charAt(type.indexOf(')') + 1)) {
            case 'V': return new byte[]{(byte) 177};
            case 'J': return new byte[]{9, (byte) 173};
            case 'F': return new byte[]{11, (byte) 174};
            case 'D': return new byte[]{14, (byte) 175};
            case 'L': case '[': return new byte[]{1, (byte) 176};
            default: return new byte[]{3, (byte) 172};
        }
    }

    private static void attributes(DataInputStream in, DataOutputStream out) throws IOException {
        int count = in.readUnsignedShort();
        out.writeShort(count);
        for (int i = 0; i < count; i++) {
            out.writeShort(in.readShort());
            int length = in.readInt();
            out.writeInt(length);
            out.write(in.readNBytes(length));
        }
    }
}
