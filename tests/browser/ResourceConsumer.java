/* SPDX-License-Identifier: MIT */
import java.net.URL;
import java.net.URLClassLoader;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.HexFormat;

class ResourceConsumer {
    public static void main(String[] args) throws Exception {
        URL archive = Path.of(args[0]).toUri().toURL();
        try (var loader = new URLClassLoader(new URL[]{archive}, null)) {
            for (int i = 1; i < args.length; i += 2) {
                try (var input = loader.getResourceAsStream(args[i])) {
                    if (input == null) throw new AssertionError("missing " + args[i]);
                    var digest = HexFormat.of().formatHex(
                        MessageDigest.getInstance("SHA-256").digest(input.readAllBytes()));
                    if (!digest.equals(args[i + 1])) throw new AssertionError("different " + args[i]);
                }
            }
        }
    }
}
