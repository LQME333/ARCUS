package android.content;

import java.util.*;

public class SharedPreferences {
    public final Map<String,Object> m=new java.util.concurrent.ConcurrentHashMap<>();
    public String getString(String k,String d) { return (String)m.getOrDefault(k,d); }
    public boolean getBoolean(String k,boolean d) { return (Boolean)m.getOrDefault(k,d); }
    public long getLong(String k,long d) { return (Long)m.getOrDefault(k,d); }
    @SuppressWarnings("unchecked") public Set<String> getStringSet(String k,Set<String> d) { return (Set<String>)m.getOrDefault(k,d); }
    public Editor edit() { return new Editor(); }
    public class Editor {
        public Editor putString(String k,String v) {
            m.put(k,v);
            return this;
        }
        public Editor putBoolean(String k,boolean v) {
            m.put(k,v);
            return this;
        }
        public Editor putLong(String k,long v) {
            m.put(k,v);
            return this;
        }
        public Editor putStringSet(String k,Set<String> v) {
            m.put(k,v);
            return this;
        }
        public Editor remove(String k) {
            m.remove(k);
            return this;
        }
        public void apply() {}
        public boolean commit() { return true; }
    }
}
