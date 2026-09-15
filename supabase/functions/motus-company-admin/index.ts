import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.0';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { status: 200, headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return json(405, { success: false, message: 'Yalnızca POST desteklenir.' });
  }

  try {
    const authHeader = req.headers.get('Authorization');
    if (!authHeader?.startsWith('Bearer ')) {
      return json(401, { success: false, message: 'Oturum bulunamadı.' });
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
    const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    if (!supabaseUrl || !anonKey || !serviceKey) {
      return json(500, {
        success: false,
        message: 'Sunucu yapılandırması eksik.',
      });
    }

    const jwt = authHeader.substring(7).trim();
    const authClient = createClient(supabaseUrl, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: `Bearer ${jwt}` } },
    });
    const { data: authData, error: authError } =
      await authClient.auth.getUser(jwt);

    if (authError || !authData.user) {
      return json(401, {
        success: false,
        message: 'Oturum doğrulanamadı.',
      });
    }

    const service = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data: platformAdmin, error: platformAdminError } =
      await service
        .from('motus_platform_admins')
        .select('user_id, is_active')
        .eq('user_id', authData.user.id)
        .maybeSingle();

    if (
      platformAdminError ||
      !platformAdmin ||
      platformAdmin.is_active !== true
    ) {
      return json(403, {
        success: false,
        message: 'Bu ekran yalnızca MOTUS Süper Yönetici içindir.',
      });
    }

    const body = await req.json().catch(() => ({}));
    const action = String(body.action ?? '').trim();

    if (action === 'list_companies') {
      return await listCompanies(service);
    }

    if (action === 'create_company') {
      return await createCompany(
        service,
        authData.user.id,
        body,
      );
    }

    if (action === 'delete_company') {
      return await deleteCompany(service, authData.user.id, body);
    }

    if (action === 'set_company_active') {
      return await setCompanyActive(
        service,
        authData.user.id,
        body,
      );
    }

    return json(400, {
      success: false,
      message: 'Geçersiz Süper Yönetici işlemi.',
    });
  } catch (error) {
    console.error('motus-company-admin unexpected:', error);
    return json(500, {
      success: false,
      message:
        error instanceof Error
          ? error.message
          : 'Beklenmeyen bir hata oluştu.',
    });
  }
});

async function listCompanies(service: any) {
  const { data: companies, error: companyError } = await service
    .from('companies')
    .select('id, name, legal_name, phone, email, is_active, created_at')
    .order('created_at', { ascending: false });

  if (companyError) {
    return json(500, {
      success: false,
      message: `Firma listesi alınamadı: ${companyError.message}`,
    });
  }

  const { data: profiles, error: profileError } = await service
    .from('profiles')
    .select(
      'id, company_id, full_name, username, role, is_active, deleted_at',
    )
    .is('deleted_at', null);

  if (profileError) {
    return json(500, {
      success: false,
      message: `Personel özeti alınamadı: ${profileError.message}`,
    });
  }

  const rows = (companies ?? []).map((company: any) => {
    const members = (profiles ?? []).filter(
      (profile: any) =>
        String(profile.company_id) === String(company.id) &&
        profile.is_active === true,
    );
    const manager = members.find(
      (profile: any) => String(profile.role) === 'manager',
    );

    return {
      ...company,
      manager_name: manager?.full_name ?? '',
      manager_username: decodeQuickUsername(
        String(manager?.username ?? ''),
      ),
      manager_count: members.filter(
        (p: any) => String(p.role) === 'manager',
      ).length,
      secretary_count: members.filter(
        (p: any) => String(p.role) === 'secretary',
      ).length,
      technician_count: members.filter(
        (p: any) => String(p.role) === 'technician',
      ).length,
    };
  });

  return json(200, {
    success: true,
    companies: rows,
  });
}

async function createCompany(
  service: any,
  actorUserId: string,
  body: any,
) {
  const companyName = clean(body.company_name);
  const legalName = clean(body.legal_name);
  const companyPhone = clean(body.company_phone);
  const companyEmail = clean(body.company_email).toLowerCase();

  const managerFullName = clean(body.manager_full_name);
  const rawUsername = clean(body.manager_username).toLowerCase();
  const managerUsername = encodeQuickUsername(rawUsername);
  const managerEmail = clean(body.manager_email).toLowerCase();
  const managerPhone = clean(body.manager_phone);
  const inviteRedirectTo = clean(body.invite_redirect_to);

  if (
    !companyName ||
    !managerFullName ||
    !rawUsername ||
    !managerEmail
  ) {
    return json(400, {
      success: false,
      message:
        'Firma adı, yönetici adı, kullanıcı adı ve e-posta zorunludur.',
    });
  }

  if (!/^[a-z0-9._-]{1,30}$/.test(rawUsername)) {
    return json(400, {
      success: false,
      message:
        'Kullanıcı adı harf, rakam, nokta, tire veya alt çizgi içerebilir.',
    });
  }

  if (!managerEmail.includes('@')) {
    return json(400, {
      success: false,
      message: 'Geçerli bir yönetici e-posta adresi girin.',
    });
  }

  const { data: usernameUsed, error: usernameError } = await service
    .from('profiles')
    .select('id')
    .ilike('username', managerUsername)
    .limit(1);

  if (usernameError) {
    return json(500, {
      success: false,
      message: `Kullanıcı adı kontrol edilemedi: ${usernameError.message}`,
    });
  }

  if ((usernameUsed ?? []).length > 0) {
    return json(409, {
      success: false,
      message:
        'Bu kullanıcı adı başka bir MOTUS hesabında kullanılıyor. Farklı kullanıcı adı seçin.',
    });
  }

  const { data: company, error: companyInsertError } = await service
    .from('companies')
    .insert({
      name: companyName,
      legal_name: legalName || null,
      phone: companyPhone || null,
      email: companyEmail || null,
      is_active: true,
    })
    .select('id, name, is_active')
    .single();

  if (companyInsertError || !company) {
    return json(500, {
      success: false,
      message: `Firma oluşturulamadı: ${companyInsertError?.message ?? 'Bilinmeyen hata'}`,
    });
  }

  const companyId = company.id;

  try {
    const { error: settingsError } = await service
      .from('company_settings')
      .insert({
        company_id: companyId,
        currency_code: 'TRY',
        locale_code: 'tr-TR',
        timezone: 'Europe/Istanbul',
      });

    if (settingsError) {
      throw new Error(`Firma ayarları: ${settingsError.message}`);
    }

    const { data: authUser, error: authCreateError } =
      await service.auth.admin.inviteUserByEmail(managerEmail, {
        redirectTo: inviteRedirectTo || undefined,
        data: {
          full_name: managerFullName,
          role: 'manager',
          company_id: companyId,
        },
      });

    if (authCreateError || !authUser.user) {
      throw new Error(
        authCreateError?.message?.toLowerCase().includes('already')
          ? 'Bu e-posta adresiyle bir MOTUS kullanıcısı zaten var.'
          : `Yönetici daveti: ${authCreateError?.message ?? 'gönderilemedi'}`,
      );
    }

    const managerId = authUser.user.id;

    const { error: profileError } = await service
      .from('profiles')
      .insert({
        id: managerId,
        company_id: companyId,
        full_name: managerFullName,
        username: managerUsername,
        email: managerEmail,
        phone: managerPhone || null,
        role: 'manager',
        is_active: true,
      });

    if (profileError) {
      await service.auth.admin.deleteUser(managerId);
      throw new Error(`Yönetici profili: ${profileError.message}`);
    }

    await service.from('motus_platform_audit_logs').insert({
      actor_user_id: actorUserId,
      action: 'company_created',
      company_id: companyId,
      metadata: {
        company_name: companyName,
        manager_user_id: managerId,
        manager_full_name: managerFullName,
        manager_username: managerUsername,
      },
    });

    return json(200, {
      success: true,
      message: `${companyName} oluşturuldu.`,
      company_id: companyId,
      manager_user_id: managerId,
    });
  } catch (error) {
    console.error('create company rollback:', error);

    // Şirketi oluşturduktan sonra zincirin başka adımı patlarsa yarım firma bırakma.
    // company_settings FK cascade; profile/auth kullanıcı yukarıda ayrıca temizlenir.
    await service
      .from('companies')
      .delete()
      .eq('id', companyId);

    return json(500, {
      success: false,
      message:
        error instanceof Error
          ? error.message
          : 'Firma oluşturma tamamlanamadı.',
    });
  }
}

async function deleteCompany(
  service: any,
  actorUserId: string,
  body: any,
) {
  const companyId = clean(body.company_id);
  if (!companyId) {
    return json(400, { success: false, message: 'Firma kimliği eksik.' });
  }

  const { data: company, error: companyError } = await service
    .from('companies')
    .select('id, name')
    .eq('id', companyId)
    .maybeSingle();
  if (companyError || !company) {
    return json(404, { success: false, message: 'Firma bulunamadı.' });
  }

  const { data: profiles, error: profileError } = await service
    .from('profiles')
    .select('id')
    .eq('company_id', companyId);
  if (profileError) {
    return json(500, { success: false, message: `Firma kullanıcıları alınamadı: ${profileError.message}` });
  }

  // Önce Auth kullanıcılarını kaldır. Profil kayıtları auth FK cascade ile temizlenir.
  for (const profile of profiles ?? []) {
    const userId = String(profile.id ?? '');
    if (!userId || userId === actorUserId) continue;
    const { error } = await service.auth.admin.deleteUser(userId);
    if (error) {
      return json(500, { success: false, message: `Kullanıcı silinemedi: ${error.message}` });
    }
  }

  const { error: deleteError } = await service
    .from('companies')
    .delete()
    .eq('id', companyId);
  if (deleteError) {
    return json(500, {
      success: false,
      message: `Firma verileri silinemedi: ${deleteError.message}. Bağlı kayıtlar nedeniyle silme engellendiyse firmayı Askıya Al kullanın.`,
    });
  }

  await service.from('motus_platform_audit_logs').insert({
    actor_user_id: actorUserId,
    action: 'company_deleted',
    company_id: null,
    metadata: { company_id: companyId, company_name: company.name },
  });

  return json(200, { success: true, message: `${company.name} silindi.` });
}

async function setCompanyActive(
  service: any,
  actorUserId: string,
  body: any,
) {
  const companyId = clean(body.company_id);
  const isActive = body.is_active === true;

  if (!companyId) {
    return json(400, {
      success: false,
      message: 'Firma kimliği eksik.',
    });
  }

  const { data: company, error } = await service
    .from('companies')
    .update({
      is_active: isActive,
      updated_at: new Date().toISOString(),
    })
    .eq('id', companyId)
    .select('id, name, is_active')
    .single();

  if (error || !company) {
    return json(500, {
      success: false,
      message: `Firma durumu değiştirilemedi: ${error?.message ?? ''}`,
    });
  }

  await service.from('motus_platform_audit_logs').insert({
    actor_user_id: actorUserId,
    action: isActive ? 'company_activated' : 'company_suspended',
    company_id: companyId,
    metadata: {
      company_name: company.name,
      is_active: isActive,
    },
  });

  return json(200, {
    success: true,
    company,
  });
}

function clean(value: unknown): string {
  return String(value ?? '').trim();
}

function encodeQuickUsername(raw: string): string {
  const value = raw.trim().toLowerCase();
  if (value.length >= 3) return value;
  if (!value) return value;
  return `q_${value}`;
}

function decodeQuickUsername(stored: string): string {
  const value = stored.trim();
  if (
    value.startsWith('q_') &&
    value.length >= 3 &&
    value.length <= 4
  ) {
    return value.substring(2);
  }
  return value;
}


function json(status: number, body: unknown) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      'Content-Type': 'application/json; charset=utf-8',
    },
  });
}
