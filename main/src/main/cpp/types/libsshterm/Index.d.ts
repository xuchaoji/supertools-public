export const start: (id: number, host: string, port: number) => void;
export const auth: (id: number, user: string, password: string, key: string) => void;
export const answer: (id: number, challengeId: number, text: string) => void;
export const write: (id: number, input: string) => void;
export const resize: (id: number, cols: number, rows: number) => void;
export const close: (id: number) => void;
export const poll: (id: number) => string;
