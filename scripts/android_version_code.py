#!/usr/bin/env python3
"""Calcula o versionCode Android a partir da versão semântica da release.

Uso: python scripts/android_version_code.py <MAJOR.MINOR.PATCH>
Saída: imprime o versionCode e sai com 0; erro de uso ou versão inválida sai com 2.

Fórmula: MAJOR * 1_000_000 + MINOR * 1_000 + PATCH (1.16.0 -> 1016000).
O valor cresce junto com a versão e não depende do número da execução do CI,
então o workflow `Command Release` e um build local da mesma versão geram o mesmo
código. O Android recusa atualizar um APK por outro com versionCode menor; o último
publicado com a numeração antiga (1000 + execução ou manual) foi 1017, na 1.15.0.
"""

import re
import sys

LAST_LEGACY_CODE = 1017  # command-v1.15.0 (1.15.0+1017)
MAX_VERSION_CODE = 2_100_000_000  # limite do Google Play/Android
SEMVER = re.compile(r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$")


def version_code(version: str) -> int:
    match = SEMVER.match(version.strip())
    if not match:
        raise ValueError(f"versão inválida: {version!r} (esperado MAJOR.MINOR.PATCH)")
    major, minor, patch = (int(part) for part in match.groups())
    if minor >= 1000 or patch >= 1000:
        raise ValueError(f"MINOR e PATCH precisam ficar abaixo de 1000: {version}")
    code = major * 1_000_000 + minor * 1_000 + patch
    if code <= LAST_LEGACY_CODE:
        raise ValueError(
            f"versionCode {code} de {version} não supera o último publicado ({LAST_LEGACY_CODE})"
        )
    if code > MAX_VERSION_CODE:
        raise ValueError(
            f"versionCode {code} acima do limite do Android ({MAX_VERSION_CODE})"
        )
    return code


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__.strip().splitlines()[2], file=sys.stderr)
        return 2
    try:
        print(version_code(argv[1]))
    except ValueError as error:
        print(f"erro: {error}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
