import unittest

from ed25519_verify import verify


# Public inputs from RFC 8032 section 7.1, tests 1, 2 and 3.
_VECTORS = (
    (
        "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a",
        "",
        "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155"
        "5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b",
    ),
    (
        "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c",
        "72",
        "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da"
        "085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00",
    ),
    (
        "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025",
        "af82",
        "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac"
        "18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a",
    ),
)

_FIELD_PRIME = 2**255 - 19
_GROUP_ORDER = 2**252 + 27742317777372353535851937790883648493
_IDENTITY = (1).to_bytes(32, "little")


class Ed25519VerifyTests(unittest.TestCase):
    def test_rfc_8032_vectors(self):
        for number, vector in enumerate(_VECTORS, 1):
            with self.subTest(number=number):
                self.assertTrue(verify(*map(bytes.fromhex, vector)))

    def test_scalar_at_or_above_group_order_is_rejected(self):
        public_key, message, signature = map(bytes.fromhex, _VECTORS[0])
        s = int.from_bytes(signature[32:], "little")
        malleable_signature = signature[:32] + (s + _GROUP_ORDER).to_bytes(32, "little")
        self.assertFalse(verify(public_key, message, malleable_signature))
        self.assertFalse(verify(_IDENTITY, b"", _IDENTITY + _GROUP_ORDER.to_bytes(32, "little")))

    def test_invalid_point_encodings_are_rejected_for_public_key_and_r(self):
        public_key, message, signature = map(bytes.fromhex, _VECTORS[0])
        for encoded in (
            _FIELD_PRIME.to_bytes(32, "little"),  # Noncanonical y.
            (2).to_bytes(32, "little"),  # No square root for x.
            (1 + 2**255).to_bytes(32, "little"),  # Negative zero x.
        ):
            with self.subTest(encoded=encoded.hex()):
                self.assertFalse(verify(encoded, message, signature))
                self.assertFalse(verify(public_key, message, encoded + signature[32:]))

    def test_cofactorless_equation_uses_full_challenge(self):
        order_two = (_FIELD_PRIME - 1).to_bytes(32, "little")
        signature = _IDENTITY + bytes(32)
        # For this key and R, the challenge for this message is even, but
        # reducing it modulo L would make it odd.
        self.assertTrue(verify(order_two, b"cofactorless", signature))
        # The empty message produces an odd challenge. Multiplying both
        # sides by the cofactor would incorrectly accept this signature.
        self.assertFalse(verify(order_two, b"", signature))
