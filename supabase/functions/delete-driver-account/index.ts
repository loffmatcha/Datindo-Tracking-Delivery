import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.38.4";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    headers: { ...corsHeaders, "Content-Type": "application/json" },
    status,
  });
}

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", {
      headers: {
        ...corsHeaders,
        "Access-Control-Allow-Methods": "POST",
      },
    });
  }

  try {
    const supabaseAdmin = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
    );

    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return json({ success: false, code: "AUTH_REQUIRED" });
    }

    const token = authHeader.replace(/^Bearer\s+/i, "");
    const { data: authUser, error: authUserError } =
      await supabaseAdmin.auth.getUser(token);
    if (authUserError || !authUser.user) {
      return json({ success: false, code: "AUTH_REQUIRED" });
    }

    const { data: caller, error: callerError } = await supabaseAdmin
      .from("users")
      .select("role")
      .eq("id", authUser.user.id)
      .single();

    if (callerError || caller?.role !== "ADMIN") {
      return json({ success: false, code: "ADMIN_ONLY" });
    }

    const { driverId } = await req.json();
    if (!driverId || typeof driverId !== "string") {
      return json({ success: false, code: "DRIVER_REQUIRED" });
    }
    if (driverId === authUser.user.id) {
      return json({ success: false, code: "CANNOT_DELETE_SELF" });
    }

    const { data: profile, error: profileError } = await supabaseAdmin
      .from("users")
      .select("id, name, role")
      .eq("id", driverId)
      .maybeSingle();

    if (profileError || !profile) {
      return json({ success: false, code: "DRIVER_NOT_FOUND" });
    }

    // Block while the driver still owns unfinished work.
    const { data: activeTasks, error: activeError } = await supabaseAdmin
      .from("tasks")
      .select("id")
      .eq("assigned_driver_id", driverId)
      .neq("status", "COMPLETED")
      .limit(1);

    if (activeError) {
      throw activeError;
    }
    if (activeTasks && activeTasks.length > 0) {
      return json({
        success: false,
        code: "DRIVER_HAS_ACTIVE_TASKS",
        message:
          "Driver masih memiliki tugas aktif. Alihkan tugas lewat Ganti Driver terlebih dahulu.",
      });
    }

    const driverName = String(profile.name ?? "Driver");

    // Snapshot the driver name so history remains readable after deletion.
    await supabaseAdmin
      .from("tasks")
      .update({ assigned_driver_name: driverName })
      .eq("assigned_driver_id", driverId)
      .is("assigned_driver_name", null);
    await supabaseAdmin
      .from("tasks")
      .update({ suggested_driver_name: driverName })
      .eq("suggested_driver_id", driverId)
      .is("suggested_driver_name", null);
    await supabaseAdmin
      .from("task_history")
      .update({ actor_name: driverName })
      .eq("actor_id", driverId)
      .is("actor_name", null);
    await supabaseAdmin
      .from("task_history")
      .update({ related_driver_name: driverName })
      .eq("related_driver_id", driverId)
      .is("related_driver_name", null);

    // Deletes auth.users -> cascades users + drivers + locations; tasks and
    // task_history keep their rows via ON DELETE SET NULL.
    const { error: deleteError } = await supabaseAdmin.auth.admin.deleteUser(
      driverId,
    );
    if (deleteError) {
      throw deleteError;
    }

    return json({ success: true });
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    console.error("delete-driver-account error:", message);
    return json({ success: false, code: "DELETE_FAILED", message }, 400);
  }
});
