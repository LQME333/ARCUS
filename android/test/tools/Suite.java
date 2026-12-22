/** Runs one suite; one that stops with an error or does not end within a minute has failed. */
public class Suite {
    public static void main(String[] args) {
        Thread limit = new Thread(() -> {
            try { Thread.sleep(60000); } catch (InterruptedException e) { return; }
            System.out.println("FAIL not finished after a minute");
            Runtime.getRuntime().halt(3);
        });
        limit.setDaemon(true);
        limit.start();
        try {
            Class.forName("app.arcus.transfer." + args[0]).getMethod("main", String[].class).invoke(null, (Object) new String[0]);
            System.exit(0);
        } catch (Throwable e) {
            Throwable cause = e.getCause() != null ? e.getCause() : e;
            System.out.println("FAIL stopped by " + cause);
            cause.printStackTrace(System.out);
            System.exit(2);
        }
    }
}
