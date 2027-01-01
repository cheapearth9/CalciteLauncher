"""Adds the file types CalciteLauncher opens to a built app's Info.plist."""

import plistlib
import sys

path = sys.argv[1]
with open(path, "rb") as f:
    info = plistlib.load(f)


def document(name, uti, rank):
    return {
        "CFBundleTypeName": name,
        "CFBundleTypeRole": "Viewer",
        "LSHandlerRank": rank,
        "LSItemContentTypes": [uti],
    }


info["CFBundleDocumentTypes"] = [
    document("Java archive (mod)", "com.sun.java-archive", "Alternate"),
    document("Modrinth modpack", "com.modrinth.mrpack", "Owner"),
    document("Zip archive (resource or shader pack)", "public.zip-archive", "Alternate"),
]


def declaration(uti, description, extension):
    return {
        "UTTypeIdentifier": uti,
        "UTTypeDescription": description,
        "UTTypeConformsTo": ["public.data"],
        "UTTypeTagSpecification": {"public.filename-extension": [extension]},
    }


info["UTImportedTypeDeclarations"] = [
    declaration("com.sun.java-archive", "Java archive", "jar"),
    declaration("com.modrinth.mrpack", "Modrinth modpack", "mrpack"),
]

with open(path, "wb") as f:
    plistlib.dump(info, f, fmt=plistlib.FMT_BINARY)
