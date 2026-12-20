"""Builds the Studio files for Hitbox Plus (no Rojo needed).

    python3 tools/build_studio.py [out_dir]

Outputs:
    HitboxPlus-Model.rbxmx      Creator Store model (auto setup, TestingMode off)
    HitboxPlus-Install.rbxmx    Install folder for the Command Bar snippet (TestingMode off)
    HitboxPlus-TestPlace.rbxlx  Ready-to-play test place (TestingMode on)
"""

import itertools
import os
import sys
import xml.dom.minidom

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODULES = ["Config", "Logger", "Codec", "Geometry", "Server", "Client", "TestTools", "Updater"]
RUN_CONTEXT = {"Legacy": 0, "Server": 1, "Client": 2}
HEADER = (
    '<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" '
    'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
    'xsi:noNamespaceSchemaLocation="http://www.roblox.com/roblox.xsd" version="4">'
)

_ref = itertools.count(1)


def read(path, testing=None):
    with open(os.path.join(ROOT, path), encoding="utf-8") as f:
        text = f.read()
    if testing is not None and path.endswith("Config.luau"):
        text = text.replace("TestingMode = true,", "TestingMode = false,")
        if testing:
            text = text.replace("TestingMode = false,", "TestingMode = true,")
        assert f"TestingMode = {'true' if testing else 'false'}," in text
    assert "]]>" not in text, path
    return text


def item(cls, name, children=(), source=None, props=""):
    p = f'<string name="Name">{name}</string>'
    if source is not None:
        p += f'<ProtectedString name="Source"><![CDATA[{source}]]></ProtectedString>'
    return f'<Item class="{cls}" referent="RBX{next(_ref):08X}"><Properties>{p}{props}</Properties>{"".join(children)}</Item>'


def script(cls, name, path, testing=None, disabled=False, run_context="Legacy"):
    props = f'<bool name="Disabled">{"true" if disabled else "false"}</bool>'
    if cls == "Script":
        props += f'<token name="RunContext">{RUN_CONTEXT[run_context]}</token>'
    return item(cls, name, source=read(path, testing), props=props)


def hitboxplus(testing):
    children = [item("ModuleScript", m, source=read(f"src/HitboxPlus/{m}.luau", testing)) for m in MODULES]
    return item("ModuleScript", "HitboxPlus", children, source=read("src/HitboxPlus/init.luau"))


def punch_tool():
    props = (
        '<bool name="RequiresHandle">false</bool><bool name="CanBeDropped">false</bool>'
        '<string name="ToolTip">Hitbox Plus punch test</string>'
    )
    return item("Tool", "Punch", [script("LocalScript", "PunchClient", "example/Punch/PunchClient.client.luau")], props=props)


def part(cls, name, pos, size, rgb, extra=""):
    color = 0xFF000000 | (rgb[0] << 16) | (rgb[1] << 8) | rgb[2]
    rot = "".join(f"<R{i}{j}>{1 if i == j else 0}</R{i}{j}>" for i in range(3) for j in range(3))
    props = (
        f'<bool name="Anchored">true</bool>'
        f'<CoordinateFrame name="CFrame"><X>{pos[0]}</X><Y>{pos[1]}</Y><Z>{pos[2]}</Z>{rot}</CoordinateFrame>'
        f'<Vector3 name="size"><X>{size[0]}</X><Y>{size[1]}</Y><Z>{size[2]}</Z></Vector3>'
        f'<Color3uint8 name="Color3uint8">{color}</Color3uint8>'
        f'<token name="TopSurface">0</token><token name="BottomSurface">0</token>{extra}'
    )
    return item(cls, name, props=props)


def build_model():
    return HEADER + item("Model", "Hitbox Plus", [
        script("Script", "Loader", "model/Loader.server.luau"),
        hitboxplus(testing=False),
        script("Script", "HitboxPlusClient", "model/HitboxPlusClient.client.luau", disabled=True, run_context="Client"),
        item("Folder", "Example", [
            script("Script", "PunchServer", "example/PunchServer.server.luau", disabled=True),
            punch_tool(),
        ]),
        item("ModuleScript", "README", source=read("model/README.luau")),
    ]) + "</roblox>"


def build_install():
    return HEADER + item("Folder", "HitboxPlus_Install", [
        hitboxplus(testing=False),
        script("Script", "HitboxPlusServer", "bootstrap/HitboxPlusServer.server.luau"),
        script("LocalScript", "HitboxPlusClient", "bootstrap/HitboxPlusClient.client.luau"),
        item("Folder", "Example", [script("Script", "PunchServer", "example/PunchServer.server.luau"), punch_tool()]),
    ]) + "</roblox>"


def build_testplace():
    workspace = item("Workspace", "Workspace", [
        part("Part", "Baseplate", (0, -8, 0), (512, 16, 512), (91, 93, 105), '<bool name="Locked">true</bool>'),
        part("SpawnLocation", "SpawnLocation", (0, 0.5, 0), (12, 1, 12), (163, 162, 165),
             '<bool name="Neutral">true</bool><int name="Duration">0</int>'),
        part("Part", "Wall_A", (30, 5, 0), (2, 10, 30), (120, 124, 138)),
        part("Part", "Wall_B", (-30, 5, 0), (2, 10, 30), (120, 124, 138)),
        part("Part", "Block", (0, 2, 40), (20, 4, 10), (120, 124, 138)),
    ])
    return (
        HEADER + workspace
        + item("ReplicatedStorage", "ReplicatedStorage", [hitboxplus(testing=True)])
        + item("ServerScriptService", "ServerScriptService", [
            script("Script", "HitboxPlusServer", "bootstrap/HitboxPlusServer.server.luau"),
            script("Script", "PunchServer", "example/PunchServer.server.luau"),
        ])
        + item("StarterPlayer", "StarterPlayer", [item("StarterPlayerScripts", "StarterPlayerScripts", [
            script("LocalScript", "HitboxPlusClient", "bootstrap/HitboxPlusClient.client.luau"),
        ])])
        + item("StarterPack", "StarterPack", [punch_tool()])
        + "</roblox>"
    )


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "dist")
    os.makedirs(out, exist_ok=True)
    files = {
        "HitboxPlus-Model.rbxmx": build_model(),
        "HitboxPlus-Install.rbxmx": build_install(),
        "HitboxPlus-TestPlace.rbxlx": build_testplace(),
    }
    for name, content in files.items():
        xml.dom.minidom.parseString(content.encode("utf-8"))  # must be valid XML
        with open(os.path.join(out, name), "w", encoding="utf-8") as f:
            f.write(content)
        print("built", name)


if __name__ == "__main__":
    main()
