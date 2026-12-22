package app.arcus.transfer;

import java.util.*;
import java.util.concurrent.*;

class Home {
    String chatPeer;
    final List<String> told=new CopyOnWriteArrayList<>();
    final BlockingQueue<Link.Offer> asked=new LinkedBlockingQueue<>();
    volatile int withdrawn;
    final BlockingQueue<String> clip=new LinkedBlockingQueue<>();
    void refresh() {}
    void confirm(Link.Offer o) { asked.add(o); }
    void withdraw(Link.Offer o) { withdrawn++; }
    void tell(String s) { told.add(s); }
    void applyClipboard(String s) { clip.add(s); }
}
