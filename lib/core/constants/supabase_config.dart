class SupabaseConfig {
  static const String url = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://sqfzcotvgcuyfohfepjx.supabase.co',
  );
  
  static const String publishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
    defaultValue: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InNxZnpjb3R2Z2N1eWZvaGZlcGp4Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTExNTIzODksImV4cCI6MjEwNjcyODM4OX0.HzG705P1N89dH8xZchu3PD12-kK3IFCSK1CnkCPUer8',
  );
}
