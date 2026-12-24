package dev.brijesh.propcremote;

import java.util.Arrays;
import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import java.security.GeneralSecurityException;
import java.nio.charset.StandardCharsets;

// Independent receiver for the existing nonce | tag | ciphertext wire format.
public class BulkCipherCheck {
    public static void main(String[] args) throws Exception {
        byte[] key = new byte[32], nonce = new byte[12];
        byte[] aad = "v2|M2P|1".getBytes(StandardCharsets.UTF_8);
        for (int n : new int[]{0, 1, 65536, 2097190}) {
            nonce[0]++;
            byte[] message = new byte[n];
            Arrays.fill(message, (byte) 73);
            byte[] packet = BulkCipher.apply(true, key, nonce, aad, message);
            Cipher reference = Cipher.getInstance("AES/GCM/NoPadding");
            reference.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(key, "AES"), new GCMParameterSpec(128, nonce));
            reference.updateAAD(aad);
            byte[] expected = reference.doFinal(message);
            if (packet.length != n + 28 ||
                !Arrays.equals(packet, 0, 12, nonce, 0, 12) ||
                !Arrays.equals(packet, 12, 28, expected, n, n + 16) ||
                !Arrays.equals(packet, 28, n + 28, expected, 0, n) ||
                !Arrays.equals(message, BulkCipher.apply(false, key, nonce, aad, packet)))
                throw new AssertionError("Incompatible frame");
            packet[12] ^= 1;
            try {
                BulkCipher.apply(false, key, nonce, aad, packet);
                throw new AssertionError("Accepted invalid tag");
            } catch (GeneralSecurityException expectedFailure) {}
        }
        System.out.println("Bulk frame checks passed");
    }
}
