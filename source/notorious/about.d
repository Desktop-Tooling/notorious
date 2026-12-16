module notorious.about;

import dew;
import dui;
import notorious.versioninfo;

Widget buildAbout() @safe
{
    return VStack(
        Label(appName, LabelStyle.title1),
        Label(appVersionLine(), LabelStyle.body),
        Label("Build " ~ buildId(), LabelStyle.secondary),
        Label("Cross-platform TickTick-inspired notes, checklists & canvas studio on dui/dew + tgc. License: BSL-1.0", LabelStyle.body),
        Label("Repo: https://github.com/Desktop-Tooling/notorious", LabelStyle.tertiary),
        Label("Shortcuts: Ctrl+S Save · Ctrl+C HTML · Ctrl+Shift+C Copy as… · Ctrl+Z/Y Undo/Redo", LabelStyle.tertiary),
    ).spacing(8).padding(20);
}
