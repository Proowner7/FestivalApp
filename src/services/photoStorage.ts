import { supabase } from './supabase';

export async function uploadLivePhoto(userId: string, uri: string): Promise<string> {
  if (!supabase) throw new Error('Supabase is not configured');

  const response = await fetch(uri);
  if (!response.ok) throw new Error('Could not read the captured photo');
  const bytes = await response.arrayBuffer();
  const path = `${userId}/${Date.now()}.jpg`;

  const { error } = await supabase.storage
    .from('plurr-photos')
    .upload(path, bytes, { contentType: 'image/jpeg', upsert: false });

  if (error) throw error;
  return path;
}

export async function removeLivePhoto(path: string): Promise<void> {
  if (!supabase) throw new Error('Supabase is not configured');
  const { data, error } = await supabase.storage.from('plurr-photos').remove([path]);
  if (error) throw error;
  if (!data?.some((item) => item.name === path)) throw new Error('Photo was not removed; check storage permissions');
}

export async function getPhotoUrl(uri: string): Promise<string> {
  if (/^(https?:|file:|content:|data:|blob:)/i.test(uri)) return uri;
  if (!supabase) throw new Error('Photo storage is unavailable');
  const { data, error } = await supabase.storage.from('plurr-photos').createSignedUrl(uri, 3600);
  if (error) throw error;
  if (!data?.signedUrl) throw new Error('Could not create a photo link');
  return data.signedUrl;
}
