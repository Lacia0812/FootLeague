import type { Metadata } from "next";
import "./globals.css";
import { Theme } from "@astryxdesign/core/theme";
import { footleagueTheme } from "../theme";
import {Suspense} from 'react';
import '@astryxdesign/theme-neutral/fonts.css';

export const metadata: Metadata = {
  title: "FootLeague · Bóng đá phong trào",
  description: "Quản lý giải đấu bóng đá FootLeague",
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="vi">
      <body>
        <Theme theme={footleagueTheme} mode="light"><Suspense fallback={<p>Đang tải FootLeague…</p>}>{children}</Suspense></Theme>
      </body>
    </html>
  );
}
