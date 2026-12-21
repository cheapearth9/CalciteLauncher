import java.io.*;
import java.lang.reflect.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;

/**
 * CalciteLauncher java agent. iOS cannot spawn child processes, so Forge/NeoForge
 * install processors are run here, inside the game JVM, before Minecraft starts.
 * Spec: $AME_HOME/calcite_processors.spec (blocks of PROC / cp= / main= / arg= / END).
 * On success writes $AME_HOME/calcite_processors.done.
 */
public class CalciteAgent {
    public static void premain(String ignored) throws Exception {
        String home = System.getenv("AME_HOME");
        if (home == null) return;
        File spec = new File(home, "calcite_processors.spec");
        File done = new File(home, "calcite_processors.done");
        if (!spec.isFile() || done.exists()) return;

        List<String> lines = Files.readAllLines(spec.toPath(), StandardCharsets.UTF_8);
        String cp = null, main = null;
        List<String> args = new ArrayList<>();
        int count = 0;
        for (String line : lines) {
            if (line.equals("PROC")) { cp = null; main = null; args.clear(); }
            else if (line.startsWith("cp=")) cp = line.substring(3);
            else if (line.startsWith("main=")) main = line.substring(5);
            else if (line.startsWith("arg=")) args.add(line.substring(4));
            else if (line.equals("END")) {
                count++;
                System.out.println("[CalciteAgent] running processor " + count + ": " + main);
                run(cp, main, args.toArray(new String[0]));
            }
        }
        done.createNewFile();
        System.out.println("[CalciteAgent] " + count + " processors finished");
    }

    private static void run(String cp, String main, String[] args) throws Exception {
        List<URL> urls = new ArrayList<>();
        for (String part : cp.split(File.pathSeparator)) {
            if (!part.isEmpty()) urls.add(new File(part).toURI().toURL());
        }
        ClassLoader parent = ClassLoader.getSystemClassLoader().getParent();
        try (URLClassLoader loader = new URLClassLoader(urls.toArray(new URL[0]), parent)) {
            Class<?> c = loader.loadClass(main);
            Method m = c.getMethod("main", String[].class);
            ClassLoader old = Thread.currentThread().getContextClassLoader();
            Thread.currentThread().setContextClassLoader(loader);
            try {
                m.invoke(null, (Object) args);
            } catch (InvocationTargetException e) {
                throw new RuntimeException("Processor failed: " + main, e.getCause());
            } finally {
                Thread.currentThread().setContextClassLoader(old);
            }
        }
    }
}
