import java.lang.management.ManagementFactory;

public final class JavaArgsProbe {
    public static void main(String[] args) {
        for (String arg : ManagementFactory.getRuntimeMXBean().getInputArguments()) {
            System.out.println(arg.replace("\\", "\\\\")
                    .replace("\n", "\\n").replace("\r", "\\r")
                    .replace("\t", "\\t").replace("\f", "\\f"));
        }
    }
}
