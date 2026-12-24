import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;

public final class ShutdownHookProbe {
    public static void main(String[] args) throws Exception {
        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            try {
                Files.write(Paths.get(args[1]), "saved".getBytes(StandardCharsets.UTF_8));
            } catch (Exception exception) {
                throw new RuntimeException(exception);
            }
        }));
        Files.write(Paths.get(args[0]), "ready".getBytes(StandardCharsets.UTF_8));
        Thread.sleep(60000);
    }
}
