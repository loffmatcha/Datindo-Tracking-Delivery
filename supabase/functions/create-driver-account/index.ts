import { serve } from "https://deno.land/std@0.177.0/http/server.ts"
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.38.4"

serve(async (req) => {
  // Handle CORS preflight
  if (req.method === 'OPTIONS') {
    return new Response('ok', {
      headers: {
        'Access-Control-Allow-Origin': '*',
        'Access-Control-Allow-Methods': 'POST',
        'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
      }
    })
  }

  const corsHeaders = {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  }

  try {
    const supabaseAdmin = createClient(
      Deno.env.get('SUPABASE_URL') ?? '',
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''
    )

    const authHeader = req.headers.get('Authorization')
    if (!authHeader) {
      throw new Error('AUTH_REQUIRED')
    }

    const token = authHeader.replace(/^Bearer\s+/i, '')
    const { data: authUser, error: authUserError } = await supabaseAdmin.auth.getUser(token)
    if (authUserError || !authUser.user) {
      throw new Error('AUTH_REQUIRED')
    }

    const { data: caller, error: callerError } = await supabaseAdmin
      .from('users')
      .select('role')
      .eq('id', authUser.user.id)
      .single()

    if (callerError || caller?.role !== 'ADMIN') {
      throw new Error('ADMIN_ONLY')
    }

    const { email, password, name, phone, vehicleType, licensePlate } = await req.json()

    // Validate input. licensePlate is accepted only for backward compatibility
    // and is no longer required (task plates are captured per task).
    if (!email || !password || !name || !phone || !vehicleType) {
      throw new Error('Semua field wajib diisi.')
    }

    // 1. Create Auth User with DRIVER metadata
    const { data: userData, error: authError } = await supabaseAdmin.auth.admin.createUser({
      email: email,
      password: password,
      email_confirm: true,
      user_metadata: {
        name: name,
        phone: phone
      },
      app_metadata: {
        role: 'DRIVER'
      }
    })

    if (authError) throw authError
    const userId = userData.user.id

    // 2. Ensure public.users row exists (trigger should create it, but upsert as safety net)
    const { error: userError } = await supabaseAdmin.from('users').upsert({
      id: userId,
      name: name,
      email: email,
      phone: phone,
      role: 'DRIVER'
    }, { onConflict: 'id' })

    if (userError) {
      // Cleanup: delete auth user if users insert fails
      await supabaseAdmin.auth.admin.deleteUser(userId)
      throw userError
    }

    // 3. Create Drivers Table Record
    const normalizedPlate =
      typeof licensePlate === 'string' && licensePlate.trim().length > 0
        ? licensePlate.trim().toUpperCase()
        : null

    const { error: driverError } = await supabaseAdmin.from('drivers').insert({
      id: userId,
      vehicle_type: vehicleType,
      license_plate: normalizedPlate,
      is_online: false
    })

    if (driverError) {
      // Cleanup: delete auth user and users row if driver insert fails
      await supabaseAdmin.from('users').delete().eq('id', userId)
      await supabaseAdmin.auth.admin.deleteUser(userId)
      throw driverError
    }

    return new Response(
      JSON.stringify({ success: true, driverId: userId }),
      {
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        status: 200,
      }
    )
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error)
    console.error('create-driver-account error:', message)
    return new Response(
      JSON.stringify({ success: false, message }),
      {
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        status: 400,
      }
    )
  }
})
