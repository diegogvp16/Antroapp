"use client";

import { useEffect, useRef, useState, type FormEvent } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";
import { iniciarSesion } from "@/lib/login";
import { Turnstile, type TurnstileRef } from "@/components/turnstile";
import { AVISO_CUENTA_DADA_DE_BAJA } from "@/lib/cuenta-dada-de-baja";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";

export default function ClienteLoginPage() {
  const router = useRouter();
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [captchaToken, setCaptchaToken] = useState<string | null>(null);
  const captcha = useRef<TurnstileRef>(null);
  const [error, setError] = useState<string | null>(null);

  // Llegó aquí porque lo dieron de baja con la sesión abierta.
  useEffect(() => {
    if (new URLSearchParams(window.location.search).get("baja") === "1") setError(AVISO_CUENTA_DADA_DE_BAJA);
  }, []);

  async function handleSubmit(e: FormEvent) {
    e.preventDefault();
    setError(null);

    if (!email.trim() || !password) {
      setError("Ingresa tu correo y contraseña.");
      return;
    }

    setSubmitting(true);
    try {
      // Pasa por /api/auth/login: límite de intentos en el servidor.
      const resultado = await iniciarSesion(email.trim(), password, captchaToken);
      // El token del CAPTCHA es de un solo uso.
      captcha.current?.reiniciar();
      if (!resultado.ok) {
        setError(resultado.error);
        return;
      }
      const supabase = createClient();

      const { data: profile, error: profileError } = await supabase
        .from("profiles")
        .select("role, activo")
        .eq("id", resultado.userId)
        .maybeSingle();

      if (profileError || !profile) {
        await supabase.auth.signOut();
        setError("No pudimos verificar tu cuenta. Intenta de nuevo.");
        return;
      }

      if (["rp", "staff", "gerente"].includes(profile.role) && profile.activo !== true) {
        await supabase.auth.signOut();
        setError(AVISO_CUENTA_DADA_DE_BAJA);
        return;
      }

      if (resultado.debeCambiar) {
        router.push("/cambiar-contrasena");
        return;
      }

      switch (profile.role) {
        case "cliente":
          router.push("/cliente");
          break;
        case "rp":
          router.push("/rp/panel");
          break;
        case "staff":
        case "gerente":
          router.push("/staff/panel");
          break;
        case "dueno":
          router.push("/dueno/panel");
          break;
        case "admin":
          router.push("/admin");
          break;
        default:
          await supabase.auth.signOut();
          setError("No pudimos determinar el tipo de cuenta.");
      }
    } catch (err) {
      console.error(err);
      setError("Ocurrió un error. Intenta de nuevo.");
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <div className="flex flex-1 flex-col items-center justify-center px-6 py-16">
      <Card className="w-full max-w-sm">
        <CardHeader>
          <CardTitle>Iniciar sesión</CardTitle>
          <CardDescription>Ingresa con tu correo y contraseña.</CardDescription>
        </CardHeader>
        <CardContent className="px-6 pb-6">
          <form onSubmit={handleSubmit} className="flex flex-col gap-4">
            <div className="flex flex-col gap-1.5">
              <Label htmlFor="email">Correo</Label>
              <Input
                id="email"
                type="email"
                value={email}
                onChange={(e) => setEmail(e.target.value)}
                required
              />
            </div>
            <div className="flex flex-col gap-1.5">
              <Label htmlFor="password">Contraseña</Label>
              <Input
                id="password"
                type="password"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                required
              />
            </div>

            {error && (
              <p className="text-sm text-destructive" role="alert">
                {error}
              </p>
            )}

            <Turnstile ref={captcha} onToken={setCaptchaToken} accion="login" />

            <Button
              type="submit"
              size="lg"
              className="mt-2 h-14 w-full text-base font-semibold"
              disabled={submitting}
            >
              {submitting ? "Entrando..." : "Entrar"}
            </Button>

            <p className="text-center text-sm text-muted-foreground">
              <Link
                href="/recuperar-contrasena"
                className="font-medium text-foreground underline underline-offset-4"
              >
                ¿Olvidaste tu contraseña?
              </Link>
            </p>

            <p className="text-center text-sm text-muted-foreground">
              ¿No tienes cuenta?{" "}
              <Link
                href="/cliente/signup"
                className="font-medium text-foreground underline underline-offset-4"
              >
                Regístrate aquí
              </Link>
            </p>
          </form>
        </CardContent>
      </Card>
    </div>
  );
}
