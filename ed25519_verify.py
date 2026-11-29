"""Verify Ed25519 signatures using RFC 8032 sections 5.1.3, 5.1.4 and 5.1.7."""

from hashlib import sha512


_P = 2**255 - 19
_L = 2**252 + 27742317777372353535851937790883648493
_D = -121665 * pow(121666, -1, _P) % _P
_SQRT_MINUS_ONE = pow(2, (_P - 1) // 4, _P)

# Extended coordinates (X, Y, Z, T), with x = X/Z, y = Y/Z, xy = T/Z.
_IDENTITY = (0, 1, 1, 0)
_BASE_X = 15112221349535400772501151409588531511454012693041857206046113283949847762202
_BASE_Y = 4 * pow(5, -1, _P) % _P
_BASE_POINT = (_BASE_X, _BASE_Y, 1, _BASE_X * _BASE_Y % _P)


def _decode_point(encoded):
    value = int.from_bytes(encoded, "little")
    sign = value >> 255
    y = value & (2**255 - 1)
    if y >= _P:
        return None

    # Recover x from x² = (y² - 1) / (d*y² + 1) in the field.
    y_squared = y * y % _P
    x_squared = (y_squared - 1) * pow(_D * y_squared + 1, -1, _P) % _P
    x = pow(x_squared, (_P + 3) // 8, _P)
    if x * x % _P != x_squared:
        x = x * _SQRT_MINUS_ONE % _P
    if x * x % _P != x_squared or (x == 0 and sign):
        return None
    if x & 1 != sign:
        x = _P - x
    return x, y, 1, x * y % _P


def _add(left, right):
    x1, y1, z1, t1 = left
    x2, y2, z2, t2 = right
    a = (y1 - x1) * (y2 - x2)
    b = (y1 + x1) * (y2 + x2)
    c = 2 * _D * t1 * t2
    d = 2 * z1 * z2
    e, f, g, h = b - a, d - c, d + c, b + a
    return e * f % _P, g * h % _P, f * g % _P, e * h % _P


def _multiply(scalar, point):
    result = _IDENTITY
    while scalar:
        if scalar & 1:
            result = _add(result, point)
        point = _add(point, point)
        scalar >>= 1
    return result


def verify(public_key: bytes, message: bytes, signature: bytes) -> bool:
    """Check a raw 32-byte public key and 64-byte signature."""
    if len(public_key) != 32 or len(signature) != 64:
        return False
    encoded_r = signature[:32]
    s = int.from_bytes(signature[32:], "little")
    if s >= _L:
        return False
    r = _decode_point(encoded_r)
    a = _decode_point(public_key)
    if r is None or a is None:
        return False

    # Use the full challenge because decoded points may have a torsion component.
    k = int.from_bytes(sha512(encoded_r + public_key + message).digest(), "little")
    # [S]B = R + [k]A, comparing affine coordinates by cross-multiplication.
    x1, y1, z1, _ = _multiply(s, _BASE_POINT)
    x2, y2, z2, _ = _add(r, _multiply(k, a))
    return (x1 * z2 - x2 * z1) % _P == 0 and (y1 * z2 - y2 * z1) % _P == 0
