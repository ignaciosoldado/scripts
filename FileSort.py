
#!/usr/bin/env python3
"""
file_organizer.py

Organizes files into subdirectories according to their extensions.

Usage:
    python file_organizer.py
    python file_organizer.py /path/to/folder
    python file_organizer.py /path/to/folder --dry-run
    python file_organizer.py /path/to/folder --recursive
"""

from __future__ import annotations

import argparse
import logging
import os
import shutil
import sys

from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path


# --------------------------------------------------------------------------- #
# Configuration
# --------------------------------------------------------------------------- #

ORGANIZER: dict[str, set[str]] = {
    "Documents": {".pdf", ".doc", ".docx", ".odt", ".txt",
                  ".rtf", ".xlsx", ".xls", ".csv", ".pptx"},
    "Images": {".jpg", ".jpeg", ".png", ".gif", ".svg",
               ".webp", ".bmp", ".tiff", ".ico"},
    "Videos": {".mp4", ".mkv", ".mov", ".avi", ".wmv",
               ".flv", ".webm"},
    "Audio": {".mp3", ".wav", ".flac", ".aac", ".ogg", ".m4a"},
    "Comprimidos": {".zip", ".rar", ".tar", ".gz", ".7z",
                    ".bz2", ".xz"},
    "Programas": {".exe", ".msi", ".dmg", ".deb", ".rpm",
                  ".app"},
}

DEFAULT_PATH = Path.cwd()

logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s",
)

logger = logging.getLogger(__name__)


# --------------------------------------------------------------------------- #
# Data structures
# --------------------------------------------------------------------------- #

@dataclass
class Summary:
    processed: int = 0
    moved: int = 0
    skipped_hidden: int = 0
    skipped_directories: int = 0
    unclassified: list[str] = field(default_factory=list)
    errors: list[str] = field(default_factory=list)


# --------------------------------------------------------------------------- #
# Argument parsing
# --------------------------------------------------------------------------- #

def parse_arguments() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Organiza archivos según su extensión."
    )

    parser.add_argument(
        "path",
        nargs="?",
        type=Path,
        default=DEFAULT_PATH,
        help="Carpeta que deseas organizar.",
    )

    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Simula los movimientos sin modificar archivos.",
    )

    parser.add_argument(
        "--recursive",
        action="store_true",
        help="Incluye archivos de subdirectorios.",
    )

    parser.add_argument(
        "--include-hidden",
        action="store_true",
        help="Incluye archivos ocultos.",
    )

    return parser.parse_args()


# --------------------------------------------------------------------------- #
# Classification
# --------------------------------------------------------------------------- #

def classify_file(path: Path) -> str | None:
    extension = path.suffix.lower()

    for folder, extensions in ORGANIZER.items():
        if extension in extensions:
            return folder

    return None


# --------------------------------------------------------------------------- #
# Destination management
# --------------------------------------------------------------------------- #

def get_unique_destination(destination: Path) -> Path:
    """Find an available filename without overwriting existing files."""

    if not destination.exists():
        return destination

    stem = destination.stem
    suffix = destination.suffix
    parent = destination.parent

    counter = 1

    while True:
        candidate = parent / f"{stem}({counter}){suffix}"

        if not candidate.exists():
            return candidate

        counter += 1


def move_file(source: Path, destination: Path) -> Path:
    """Move a file without intentionally overwriting an existing file."""

    destination.parent.mkdir(parents=True, exist_ok=True)

    # Recheck immediately before moving.
    destination = get_unique_destination(destination)

    shutil.move(str(source), str(destination))

    return destination


# --------------------------------------------------------------------------- #
# Core logic
# --------------------------------------------------------------------------- #

def classify_files(
    source_path: Path,
    dry_run: bool = False,
    recursive: bool = False,
    include_hidden: bool = False,
) -> Summary:

    summary = Summary()

    if not source_path.exists():
        logger.error("La ruta no existe: %s", source_path)
        summary.errors.append(str(source_path))
        return summary

    if not source_path.is_dir():
        logger.error("La ruta no es una carpeta: %s", source_path)
        summary.errors.append(str(source_path))
        return summary

    if not os.access(source_path, os.R_OK | os.W_OK):
        logger.error("Permisos insuficientes: %s", source_path)
        summary.errors.append(str(source_path))
        return summary

    files = (
        source_path.rglob("*")
        if recursive
        else source_path.iterdir()
    )

    # Snapshot prevents newly created destination folders from
    # being considered during the same execution.
    entries = list(files)

    for path in entries:

        if path.is_symlink():
            continue

        if not path.is_file():
            continue

        if not include_hidden and any(
            part.startswith(".")
            for part in path.relative_to(source_path).parts
        ):
            summary.skipped_hidden += 1
            continue

        summary.processed += 1

        category = classify_file(path)

        if category is None:
            summary.unclassified.append(str(path.relative_to(source_path)))
            continue

        destination_folder = source_path / category

        # Prevent files already inside category folders from
        # being processed again during recursive execution.
        if path.parent == destination_folder:
            continue

        destination = destination_folder / path.name

        if dry_run:
            destination = get_unique_destination(destination)
            logger.info(
                "[SIMULACIÓN] %s -> %s",
                path.relative_to(source_path),
                destination.relative_to(source_path),
            )
            summary.moved += 1
            continue

        try:
            final_path = move_file(path, destination)

            logger.info(
                "Movido: %s -> %s",
                path.relative_to(source_path),
                final_path.relative_to(source_path),
            )

            summary.moved += 1

        except OSError as error:
            logger.error("Error con %s: %s", path, error)
            summary.errors.append(str(path))

    return summary


# --------------------------------------------------------------------------- #
# Reporting
# --------------------------------------------------------------------------- #

def print_summary(summary: Summary, dry_run: bool = False) -> None:

    title = "SIMULACIÓN" if dry_run else "ORGANIZACIÓN"

    print("\n" + "=" * 50)
    print(f"           RESUMEN DE {title}")
    print("=" * 50)

    print(f"Archivos procesados : {summary.processed}")
    print(f"Archivos movidos    : {summary.moved}")
    print(f"Archivos ocultos    : {summary.skipped_hidden}")
    print(f"Archivos sin clasificar: {len(summary.unclassified)}")
    print(f"Errores             : {len(summary.errors)}")

    if summary.unclassified:
        print("\nSin clasificar:")

        for filename in summary.unclassified:
            print(f"  - {filename}")

    if summary.errors:
        print("\nErrores:")

        for filename in summary.errors:
            print(f"  - {filename}")

    if dry_run:
        print("\nSimulación completada. No se modificaron archivos.")

    print("=" * 50)


# --------------------------------------------------------------------------- #
# Entry point
# --------------------------------------------------------------------------- #

def main() -> int:

    args = parse_arguments()
    source = args.path.expanduser().resolve()

    logger.info("Carpeta objetivo: %s", source)

    summary = classify_files(
        source_path=source,
        dry_run=args.dry_run,
        recursive=args.recursive,
        include_hidden=args.include_hidden,
    )

    print_summary(summary, args.dry_run)

    return 1 if summary.errors else 0


if __name__ == "__main__":
    sys.exit(main())
