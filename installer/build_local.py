"""Build a Windows test installer from HEAD without preparing a publication."""
import argparse
from datetime import date
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from installer import build_installer
from tool.release.installer_key_evidence import digest


def prepare_version(source: Path, requested: str | None) -> str:
    pubspec = source / "pubspec.yaml"
    text = pubspec.read_text(encoding="utf-8")
    current = re.search(r"(?m)^version: +(\d+)\.(\d+)\.(\d+)\+\d+ *$", text)
    if not current:
        raise ValueError("Versão inválida no pubspec.yaml de HEAD.")
    major, minor, patch = map(int, current.groups())
    full = requested if requested is not None else f"{major}.{minor}.{patch + 1}+1"
    component = r"(?:0|[1-9][0-9]*)"
    if not re.fullmatch(rf"{component}\.{component}\.{component}\+[1-9][0-9]*", full):
        raise ValueError("Use --version MAJOR.MINOR.PATCH+BUILD, com BUILD positivo.")
    short = full.split("+")[0]
    if tuple(map(int, short.split("."))) <= (major, minor, patch):
        raise ValueError("Escolha uma versão curta superior à de HEAD.")

    changelog = source / "CHANGELOG.md"
    notes = changelog.read_text(encoding="utf-8")
    pending = re.search(r"(?m)^## (?:Unreleased|\[Unreleased\])$", notes)
    if not pending:
        raise ValueError("Seção Unreleased ausente no CHANGELOG.md.")
    entry = (f"\n\n## {short} - {date.today()}\nBuild: {full}\nStatus: local\n"
             "\n- Local test installer from HEAD.")
    changelog.write_text(notes[:pending.end()] + entry + notes[pending.end():], encoding="utf-8")
    pubspec.write_text(text[:current.start()] + f"version: {full}" + text[current.end():], encoding="utf-8")
    return full


def build(source: Path, full: str, keys: str) -> Path:
    env = dict(os.environ, AUTO_UPDATE_FEED_PUBLIC_KEY=keys, PYTHONUTF8="1")
    if not shutil.which("ISCC"):
        inno = Path(env.get("ProgramFiles", r"C:\Program Files")) / "Inno Setup 7"
        if (inno / "ISCC.exe").is_file():
            env["PATH"] = str(inno) + os.pathsep + env["PATH"]

    def run(*args: str) -> None:
        subprocess.run([sys.executable, *args], cwd=source, env=env, check=True)

    short, number = full.split("+")
    # The exported tree has no Git metadata. Never query remote tags here.
    checks = ("tool/release/release_preflight.py", "--version", short,
              "--build-number", number, "--allow-dirty", "--allow-existing-tag", "--require-iscc")
    run("installer/update_version.py")
    run(*checks)
    run("installer/build_installer.py")
    run(*checks, "--check-installer", "--feed-public-key", keys)
    return source / "installer" / "dist" / f"PlugAgente-Setup-{short}.exe"


def save(installer: Path, dist: Path, full: str, commit: str) -> Path:
    checksum = digest(installer)
    installer.with_suffix(".exe.sha256").write_text(
        f"{checksum}  {installer.name}\n", encoding="ascii")
    dist.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dist) as staging:
        folder = Path(staging)
        for path in (installer, installer.with_suffix(".keys.json"), installer.with_suffix(".exe.sha256")):
            shutil.copyfile(path, folder / path.name)
        if digest(folder / installer.name) != checksum:
            raise ValueError("SHA-256 divergente após copiar o instalador.")
        target = dist / f"teste-local-{full}-{commit[:8]}-{folder.name}"
        folder.rename(target)
    return target / installer.name


def main() -> None:
    parser = argparse.ArgumentParser(description="Gera um instalador Windows de HEAD sem publicar.")
    parser.add_argument("--version", help="MAJOR.MINOR.PATCH+BUILD (padrão: próximo patch +1)")
    parser.add_argument("--trust-checkout", action="store_true",
                        help="Confiar nesta pasta somente para a leitura local pelo Git.")
    args = parser.parse_args()
    keys = build_installer.configure_native_feed_keys()
    if not keys:
        raise ValueError("Defina AUTO_UPDATE_FEED_PUBLIC_KEY no ambiente ou no .env.")
    git = ["git"]
    if args.trust_checkout:
        git.extend(["-c", f"safe.directory={ROOT.as_posix()}"])
    commit = subprocess.check_output([*git, "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    print(f"Somente HEAD {commit}. Alterações sem commit ficam de fora.", flush=True)
    with tempfile.TemporaryDirectory(prefix="qa-") as temp:
        source = Path(temp)
        archive = source / "source.tar"
        subprocess.run([*git, "archive", "--format=tar", "-o", str(archive), commit],
                       cwd=ROOT, check=True)
        with tarfile.open(archive) as snapshot:
            snapshot.extractall(source, filter="data")
        full = prepare_version(source, args.version)
        print(f"Gerando {full} para teste local.", flush=True)
        installer = build(source, full, keys)
        result = save(installer, ROOT / "installer" / "dist", full, commit)
    print(f"Instalador local verificado em {result}")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(f"Falha ao executar {error.cmd[0]} (código {error.returncode}).")
    except (OSError, ValueError, tarfile.TarError) as error:
        sys.exit(str(error))
