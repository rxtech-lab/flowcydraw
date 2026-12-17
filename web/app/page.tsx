"use client";
import dynamic from "next/dynamic";
const Studio = dynamic(() => import("../components/Studio"), { ssr: false });
export default function Page() {
  return <Studio />;
}
