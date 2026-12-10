import type { Metadata } from "next";
import * as Sentry from "@sentry/nextjs";
import { requireProfile } from "@/lib/auth/session";
import { createClient } from "@/lib/supabase/server";
import { fetchMyVehicleRows, toGarageCars, type GarageCar } from "@/lib/home/vehicle";
import { ProfileView } from "@/components/profile/ProfileView";

export const metadata: Metadata = {
  title: "Your profile",
  robots: { index: false, follow: false },
};

async function loadCars(): Promise<{ cars: GarageCar[]; failed: boolean }> {
  const supabase = await createClient();
  const rows = await fetchMyVehicleRows(supabase);
  if (!rows) {
    Sentry.captureMessage("Could not load the driver's cars", { level: "error", tags: { surface: "profile-cars" } });
    return { cars: [], failed: true };
  }
  return { cars: toGarageCars(rows), failed: false };
}

export default async function ProfilePage() {
  const profile = await requireProfile("/profile");
  const { cars, failed } = await loadCars();
  return <ProfileView profile={profile} cars={cars} carsError={failed} />;
}
