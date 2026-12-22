package android.content;

public class ClipboardManager {
    public interface OnPrimaryClipChangedListener { void onPrimaryClipChanged(); }
    public ClipData getPrimaryClip() { return null; }
    public void setPrimaryClip(ClipData c) {}
    public void addPrimaryClipChangedListener(OnPrimaryClipChangedListener l) {}
    public void removePrimaryClipChangedListener(OnPrimaryClipChangedListener l) {}
}
