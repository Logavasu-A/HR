update company set code = upper(code) where code <> upper(code);

alter table company add constraint company_code_uppercase_check check (code = upper(code));
