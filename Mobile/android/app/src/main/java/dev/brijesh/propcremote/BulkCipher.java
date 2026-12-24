package dev.brijesh.propcremote;

import java.security.GeneralSecurityException;
import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/** One call per large packet. No session state is retained on Android. */
public final class BulkCipher {
    private BulkCipher() {}

    public static byte[] apply(boolean encrypt, byte[] key, byte[] nonce,
                               byte[] aad, byte[] input) throws GeneralSecurityException {
        if (key.length != 32 || nonce.length != 12 || (!encrypt && input.length < 28))
            throw new GeneralSecurityException("Invalid packet parameters");
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(encrypt ? Cipher.ENCRYPT_MODE : Cipher.DECRYPT_MODE,
                new SecretKeySpec(key, "AES"), new GCMParameterSpec(128, nonce));
        cipher.updateAAD(aad);
        if (encrypt) {
            // JCA appends the tag. ProPcRemote places it immediately after the nonce.
            byte[] sealed = cipher.doFinal(input);
            byte[] packet = new byte[input.length + 28];
            System.arraycopy(nonce, 0, packet, 0, 12);
            System.arraycopy(sealed, input.length, packet, 12, 16);
            System.arraycopy(sealed, 0, packet, 28, input.length);
            return packet;
        }
        byte[] sealed = new byte[input.length - 12];
        System.arraycopy(input, 28, sealed, 0, input.length - 28);
        System.arraycopy(input, 12, sealed, input.length - 28, 16);
        return cipher.doFinal(sealed);
    }
}
