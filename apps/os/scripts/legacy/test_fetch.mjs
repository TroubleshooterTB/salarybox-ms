import { createClient } from '@supabase/supabase-js';
import fs from 'fs';
const envFile = fs.readFileSync('.env.local', 'utf8');
const envVars = envFile.split('\n').reduce((acc, line) => {
  const [key, val] = line.split('=');
  if(key) acc[key] = val;
  return acc;
}, {});
const supabase = createClient(envVars.NEXT_PUBLIC_SUPABASE_URL, envVars.NEXT_PUBLIC_SUPABASE_ANON_KEY);

async function fetchInChunks(table, column, values, queryBuilder, chunkSize = 5) {
  let allData = [];
  for (let i = 0; i < values.length; i += chunkSize) {
    const chunk = values.slice(i, i + chunkSize);
    let query = supabase.from(table).select('*').in(column, chunk);
    query = queryBuilder(query);
    const { data, error } = await query;
    if (error) throw error;
    if (data) allData = allData.concat(data);
  }
  return allData;
}

async function main() {
  const { data: profiles } = await supabase.from('profiles').select('*');
  const profileIds = profiles.map(p => p.id);
  const startDate = new Date(2026, 7, 1).toISOString();
  const endDate = new Date(2026, 8, 0, 23, 59, 59).toISOString();
  
  const attendance = await fetchInChunks('attendance', 'user_id', profileIds, q => q.gte('timestamp', startDate).lte('timestamp', endDate));
  console.log(`Total attendance records fetched: ${attendance.length}`);
  
  // also test without chunks
  let query = supabase.from('attendance').select('*').in('user_id', profileIds).gte('timestamp', startDate).lte('timestamp', endDate);
  const { data: noChunkData } = await query;
  console.log(`Total attendance records without chunks (will be capped at 1000): ${noChunkData.length}`);
}
main();
