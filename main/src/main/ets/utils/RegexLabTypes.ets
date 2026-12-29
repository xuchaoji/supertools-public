export interface RegexLabRequest {
  pattern: string;
  flags: string;
  text: string;
  replacement: string;
}

export interface RegexLabResult {
  error: string;
  count: number;
  details: string;
  matches: string;
  preview: string;
}
