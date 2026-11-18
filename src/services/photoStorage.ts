import { supabase } from './supabase';

export async function uploadLivePhoto(userId: string, uri: string): Promise<string> {
  if (!supabase) throw new Error('Supabase is not configured');

  const response = await fetch(uri);
  const bytes = await response.arrayBuffer();
  const path = `${userId}/${Date.now()}.jpg`;

  const { error } = await supabase.storage
    .from('plurr-photos')
    .upload(path, bytes, { contentType: 'image/jpeg', upsert: false });

  if (error) throw error;
  return path;
}
