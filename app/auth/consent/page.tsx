import { Suspense } from "react";
import { AuthConsent } from "@/components/AuthConsent";

export const metadata = { title: "確認使用資格 - 雜事房" };

export default function AuthConsentPage() {
  return <Suspense><AuthConsent /></Suspense>;
}
