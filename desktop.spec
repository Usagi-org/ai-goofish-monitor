# -*- mode: python ; coding: utf-8 -*-
"""PyInstaller one-folder Windows desktop distribution (lean runtime only).

Build with the isolated interpreter created by build_windows.ps1
(.venv-build) so that the base Anaconda environment — torch, scipy,
sklearn, PyQt/PySide, jupyter, etc. — can never leak into the bundle.
"""
from pathlib import Path

from PyInstaller.utils.hooks import collect_data_files, collect_submodules

ROOT = Path(SPECPATH).resolve()

datas = []
binaries = []
hiddenimports = []

# Playwright ships its Node driver + package data; collect those explicitly
# instead of collect_all() so tests are not bundled.
datas += collect_data_files("playwright")
hiddenimports += collect_submodules("playwright")

hiddenimports += collect_submodules("src")
hiddenimports += [
    "uvicorn.logging",
    "uvicorn.loops.auto",
    "uvicorn.protocols.http.auto",
    "uvicorn.protocols.http.h11_impl",
    "uvicorn.protocols.http.httptools_impl",
    "uvicorn.lifespan.on",
    "uvicorn.protocols.websockets.auto",
    "uvicorn.protocols.websockets.websockets_impl",
    "uvicorn.workers",
    "uvicorn.config",
    "uvicorn.server",
    "uvicorn.main",
    "fastapi",
    "starlette",
    "pydantic_settings",
    "apscheduler",
    "anyio",
    "dotenv",
    "httpx",
    "httpcore",
    "openai",
    "socksio",
]

# Application assets. Mutable state is created on first launch under
# %LOCALAPPDATA%\\AiGoofishMonitor, never inside this bundled directory.
for folder in ("dist", "prompts", "static", "src"):
    source = ROOT / folder
    if source.exists():
        datas.append((str(source), folder))
for filename in ("config.json.example", "DISCLAIMER.md"):
    source = ROOT / filename
    if source.exists():
        datas.append((str(source), "."))

# NOTE: the Playwright browser cache is copied next to the executable by
# build_windows.ps1 (release\XianyuMonitor\ms-playwright). Bundling it here as
# well would duplicate ~740 MB, so it is intentionally not added to datas.

analysis = Analysis(
    [str(ROOT / "desktop_launcher.py")],
    pathex=[str(ROOT)],
    binaries=binaries,
    datas=datas,
    hiddenimports=hiddenimports,
    hookspath=[],
    hooksconfig={},
    runtime_hooks=[],
    excludes=[
        # Test / tooling
        "pytest", "coverage", "_pytest", "unittest", "pydoc",
        # Alternate Qt bindings and GUI toolkits
        "PyQt5", "PyQt6", "PySide2", "PySide6", "shiboken2", "shiboken6",
        "wx", "gi", "gtk", "tkinter", "_tkinter",
        # Scientific / ML stacks never imported by this app
        "numpy", "scipy", "pandas", "matplotlib", "sklearn", "skimage",
        "torch", "torchvision", "tensorflow", "keras", "transformers",
        "numba", "llvmlite", "bokeh", "dask", "distributed", "pyarrow",
        "h5py", "tables", "statsmodels", "sympy", "networkx", "astropy",
        "cv2", "onnxruntime", "xarray", "zarr", "numba", "botocore", "boto3",
        "s3fs", "fsspec", "lz4", "zmq", "IPython", "ipykernel", "ipywidgets",
        "jupyter", "jupyter_server", "jupyter_client", "notebook", "nbformat",
        "nbconvert", "sphinx", "docutils", "black", "jedi", "parso",
        "pygments", "sqlalchemy", "flask", "werkzeug", "altair", "panel",
        "plotly", "holoviews", "param", "pyviz_comms", "cryptography",
        "bcrypt", "argon2", "lxml", "bs4", "html5lib", "soupsieve",
        # Removed unused runtime dependencies
        "PIL", "pyzbar", "qrcode", "pypng",
    ],
    noarchive=False,
    optimize=1,
)

pyz = PYZ(analysis.pure)
exe = EXE(
    pyz,
    analysis.scripts,
    [],
    exclude_binaries=True,
    name="XianyuMonitor",
    debug=False,
    bootloader_ignore_signals=False,
    strip=False,
    upx=False,
    console=True,
    disable_windowed_traceback=False,
    argv_emulation=False,
    target_arch=None,
    codesign_identity=None,
    entitlements_file=None,
)
coll = COLLECT(
    exe,
    analysis.binaries,
    analysis.datas,
    strip=False,
    upx=False,
    upx_exclude=[],
    name="XianyuMonitor",
)
