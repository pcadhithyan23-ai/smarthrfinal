// Ambient IDE type declarations for Supabase Edge Functions (Deno runtime).
// Ignored by Deno CLI and Supabase deploy; resolves Deno globals and npm/node
// specifiers cleanly in the editor's built-in TypeScript server.

declare namespace Deno {
  export const env: {
    get(key: string): string | undefined;
  };
  export function serve(
    handler: (req: Request) => Response | Promise<Response>,
  ): void;
}

declare module 'node:buffer' {
  export class Buffer extends Uint8Array {
    static from(
      value: ArrayLike<number> | ArrayBufferLike | string,
      encoding?: string,
    ): Buffer;
  }
}

declare module 'npm:pdf-lib@1.17.1' {
  export interface RGB {
    type: 'RGB';
  }
  export function rgb(red: number, green: number, blue: number): RGB;
  export enum StandardFonts {
    Helvetica = 'Helvetica',
    HelveticaBold = 'Helvetica-Bold',
  }
  export interface PDFFont {
    widthOfTextAtSize(text: string, size: number): number;
  }
  export interface PDFPage {
    drawText(
      text: string,
      options: { x: number; y: number; size: number; font: PDFFont; color: RGB },
    ): void;
    drawRectangle(options: {
      x: number;
      y: number;
      width: number;
      height: number;
      color: RGB;
    }): void;
  }
  export class PDFDocument {
    static create(): Promise<PDFDocument>;
    addPage(size: [number, number]): PDFPage;
    embedFont(font: StandardFonts | string): Promise<PDFFont>;
    save(): Promise<Uint8Array>;
  }
}

declare module 'npm:nodemailer@6.10.1' {
  export interface SendMailOptions {
    from: string | { name: string; address: string };
    to: string;
    subject: string;
    text?: string;
    html?: string;
    attachments?: Array<{
      filename: string;
      content: unknown;
      contentType?: string;
    }>;
  }
  export interface SentMessageInfo {
    messageId?: string;
  }
  export interface Transporter {
    sendMail(options: SendMailOptions): Promise<SentMessageInfo>;
  }
  const nodemailer: {
    createTransport(options: Record<string, unknown>): Transporter;
  };
  export default nodemailer;
}

declare module 'npm:@supabase/supabase-js@2' {
  // deno-lint-ignore no-explicit-any
  export type EdgeRow = Record<string, any>;

  export type PostgrestResult<T> =
    | { data: T; error: null }
    | { data: null; error: { message?: string } };

  export interface PostgrestSingleResponse<T = EdgeRow>
    extends PromiseLike<PostgrestResult<T>> {}

  export interface PostgrestResponse<T = EdgeRow[]>
    extends PromiseLike<PostgrestResult<T>> {
    select(columns?: string): PostgrestResponse<EdgeRow[]>;
    insert(values: unknown): PostgrestResponse<EdgeRow[]>;
    update(values: unknown): PostgrestResponse<EdgeRow[]>;
    upsert(values: unknown): PostgrestResponse<EdgeRow[]>;
    delete(): PostgrestResponse<EdgeRow[]>;
    eq(column: string, value: unknown): PostgrestResponse<T>;
    neq(column: string, value: unknown): PostgrestResponse<T>;
    in(column: string, values: unknown[]): PostgrestResponse<T>;
    gt(column: string, value: unknown): PostgrestResponse<T>;
    gte(column: string, value: unknown): PostgrestResponse<T>;
    lt(column: string, value: unknown): PostgrestResponse<T>;
    lte(column: string, value: unknown): PostgrestResponse<T>;
    limit(count: number): PostgrestResponse<T>;
    order(column: string, opts?: { ascending?: boolean }): PostgrestResponse<T>;
    range(from: number, to: number): PostgrestResponse<T>;
    single(): PostgrestSingleResponse<EdgeRow>;
    maybeSingle(): PromiseLike<PostgrestResult<EdgeRow | null>>;
  }

  // deno-lint-ignore no-explicit-any
  export interface SupabaseClient<Database = any> {
    from(table: string): PostgrestResponse<EdgeRow[]>;
    // deno-lint-ignore no-explicit-any
    rpc(fn: string, params?: Record<string, unknown>): PostgrestResponse<any>;
    storage: {
      from(bucket: string): {
        download(path: string): Promise<{ data: Blob | null; error: unknown }>;
      };
    };
    auth: {
      getUser(
        jwt?: string,
      ): Promise<{ data: { user: { id: string; email?: string; email_confirmed_at?: string | null } | null }; error: unknown }>;
      admin: {
        getUserById(
          uid: string,
        ): Promise<{ data: { user: { id: string; email?: string; email_confirmed_at?: string | null } | null }; error: unknown }>;
        createUser(
          attributes: Record<string, unknown>,
        ): Promise<{ data: { user: { id: string; email?: string } | null } | null; error: { message?: string } | null }>;
      };
    };
  }

  // deno-lint-ignore no-explicit-any
  export function createClient<Database = any>(
    supabaseUrl: string,
    supabaseKey: string,
  ): SupabaseClient<Database>;
}
