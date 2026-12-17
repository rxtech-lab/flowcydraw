import "./style.css";
import "@excalidraw/excalidraw/index.css";
import type { ReactNode } from "react";
export const metadata = {
  title: "FlowcyDraw",
  description: "Sketch, organize and share editable drawings.",
  icons: { icon: "/icon.png" },
};
export default function Root({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <body>
        <script
          dangerouslySetInnerHTML={{
            __html: "window.EXCALIDRAW_ASSET_PATH='/'",
          }}
        />
        {children}
      </body>
    </html>
  );
}
