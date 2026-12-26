import { NextResponse } from "next/server";
import { IOS_APP } from "@/lib/invite";

/**
 * Served at `/.well-known/apple-app-site-association` (rewrite in
 * next.config.ts). Apple fetches it to confirm this site and the iOS app
 * belong together:
 *
 *  - `appclips` lets invite links launch the App Clip.
 *  - `applinks` makes the same links open the full app once it's installed.
 *  - `webcredentials` lets iOS offer a password saved on this site in the app and
 *    the App Clip, and the other way round.
 *
 * Must be JSON, over HTTPS, with no redirect — hence a route rather than a
 * static file, which hosts tend to serve as octet-stream without an extension.
 */
export function GET() {
  return NextResponse.json(
    {
      appclips: { apps: [IOS_APP.clipAppId] },
      applinks: {
        details: [
          {
            appIDs: [IOS_APP.appId, IOS_APP.clipAppId],
            components: [{ "/": "/invite/*", comment: "Event invite links" }],
          },
        ],
      },
      webcredentials: { apps: [IOS_APP.appId, IOS_APP.clipAppId] },
    },
    { headers: { "Cache-Control": "public, max-age=3600" } },
  );
}
