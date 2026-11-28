import { createClient } from '@supabase/supabase-js';

const supabaseUrl = 'https://mqstsxuscqbxnyejhixk.supabase.co';
const supabaseKey = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im1xc3RzeHVzY3FieG55ZWpoaXhrIiwicm9sZSI6InNlcnZpY2Vfcm9sZSIiwiaWF0IjoxNzg5NzYwMDA5LCJleHAiOjIxMDUzMzYwMDl9.YHaHGA5sBoUfneOzzh87WCuiSlqwKTrhLMEd3vriun4';

const supabase = createClient(supabaseUrl, supabaseKey);

const sql = `
-- Add reward_code column to orders table
alter table public.orders add column if not exists reward_code text;
create index if not exists orders_reward_code_idx on public.orders (reward_code) where reward_code is not null;
`;

async function runMigration() {
  try {
    // Try to execute SQL via a custom RPC function
    const { data, error } = await supabase.rpc('exec_sql', { sql });
    if (error) {
      console.error('Error:', error);
      // Try alternative approach - direct SQL
      const { data: data2, error: error2 } = await supabase.from('_temp').select('*').limit(0);
      console.log('Alternative approach:', data2, error2);
    } else {
      console.log('Success:', data);
    }
  } catch (e) {
    console.error('Exception:', e);
  }
}

runMigration();