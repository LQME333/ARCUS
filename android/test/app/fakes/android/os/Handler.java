package android.os;

import java.util.*;

/** One queue with a clock the test moves. */
public class Handler {
    public static long now;
    static class T {
        long at;
        Runnable r;
    }
    static final List<T> q=new ArrayList<>();
    public Handler(Looper l) {}
    public Handler() {}
    public final synchronized boolean post(Runnable r) { return postDelayed(r,0); }
    public final boolean postDelayed(Runnable r,long d) {
        synchronized(q) {
            T t=new T();
            t.at=now+d;
            t.r=r;
            q.add(t);
        }
        return true;
    }
    public final void removeCallbacks(Runnable r) { synchronized(q){q.removeIf(t->t.r==r);} }
    public final void removeCallbacksAndMessages(Object o) {}
    public static void run(long ms) {
        long end=now+ms;
        while(true) {
            T n=null;
            synchronized(q) {
                for(T t:q)if(t.at<=end&&(n==null||t.at<n.at))n=t;
                if(n!=null) {
                    q.remove(n);
                    now=Math.max(now,n.at);
                }
            }
            if(n==null)break;
            try { n.r.run(); } catch(RuntimeException|LinkageError e) {
                boolean ui=false;
                for(StackTraceElement x:e.getStackTrace())ui|=x.getMethodName().equals("redraw");
                if(!ui)throw e;
            }
        }
        now=end;
    }
}
