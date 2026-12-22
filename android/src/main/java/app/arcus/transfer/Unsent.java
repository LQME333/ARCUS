package app.arcus.transfer;
import android.os.SystemClock;

/**
 * The last message that could not be confirmed. Sent again soon it keeps its id, so the other side shows it only once
 * if it had arrived after all. Later the same words are a new message: with the old id they would be taken for the old one.
 */
final class Unsent {
    private static final long KEPT = 5 * 60000;
    final String peer, text, id;
    private final long at = SystemClock.elapsedRealtime();
    private Unsent(String peer, String text, String id) { this.peer = peer; this.text = text; this.id = id; }

    /** For a message about to be sent, after the last unconfirmed one (or null). */
    static Unsent next(Unsent last, String peer, String text) {
        boolean again = last != null && last.peer.equals(peer) && last.text.equals(text) && SystemClock.elapsedRealtime() - last.at < KEPT;
        return new Unsent(peer, text, again ? last.id : Link.id());
    }
}
