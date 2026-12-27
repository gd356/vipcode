import os

struct Block {
kind string
}

struct StructField {
name    string
is_str  bool
def_val string
}

struct StructDef {
name   string
fields []StructField
}

fn similarity(a string, b string) int {
mut matches := 0
for ch in a.runes() {
if b.contains(ch.str()) { matches++ }
}
return matches
}

fn find_similar(name string, vars []string) string {
mut best := ''
mut best_score := 0
for v in vars {
if int_abs(v.len - name.len) <= 2 {
score := similarity(name, v)
if score > best_score && score >= name.len - 1 {
best_score = score
best = v
}
}
}
return best
}

fn int_abs(x int) int {
return if x < 0 { -x } else { x }
}

fn extract_identifiers(expr string) []string {
mut ids := []string{}
mut cur := ''
mut in_str := false
for i := 0; i < expr.len; i++ {
c := expr[i]
if c == `"` {
in_str = !in_str
continue
}
if in_str { continue }
if (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`) || c == `_` || c == `.` || (cur.len > 0 && c >= `0` && c <= `9`) {
cur += c.ascii_str()
} else {
if cur.len > 0 {
base := if cur.contains('.') { cur.split('.')[0] } else { cur }
if base !in ['input', 'rand', 'load', 'true', 'false', 'and', 'or', 'catch', 'c_call'] {
ids << base
}
cur = ''
}
}
}
if cur.len > 0 {
base := if cur.contains('.') { cur.split('.')[0] } else { cur }
if base !in ['input', 'rand', 'load', 'true', 'false', 'and', 'or', 'catch', 'c_call'] {
ids << base
}
}
return ids
}

fn check_expr_vars(expr string, vars []string, funcs []string, line_num int, line string) bool {
if expr.starts_with('c_call ') { return true }
ids := extract_identifiers(expr)
for id in ids {
if id !in vars && id !in funcs {
println('Ошибка Vipcode [строка ${line_num}]: неизвестное имя "${id}"')
println('  ${line_num} | ${line}')
hint := find_similar(id, vars)
if hint != '' {
println('      ^ Подсказка Zig-чекера: возможно, вы имели в виду "${hint}"?')
} else {
println('      ^ Переменная или функция "${id}" не объявлена выше по коду.')
}
return false
}
}
return true
}

fn format_cond(raw string, str_vars []string) string {
mut cond := raw.replace(' and ', ' && ').replace(' or ', ' || ')
if cond.contains('==') && cond.contains('"') {
parts := cond.split('==')
if parts.len == 2 {
left := parts[0].trim_space()
right := parts[1].trim_space()
if left in str_vars || right in str_vars {
return 'strcmp(${left}, ${right}) == 0'
}
}
}
return cond
}

fn resolve_imports(source_file string) ?[]string {
raw_code := os.read_file(source_file) or { return none }
mut result := []string{}
for idx, raw_line in raw_code.split_into_lines() {
trimmed := raw_line.trim_space()
if trimmed.starts_with('import ') {
mut mod_path := trimmed[7..].trim_space()
if mod_path.starts_with('"') && mod_path.ends_with('"') && mod_path.len >= 2 {
mod_path = mod_path[1..mod_path.len - 1]
}
if !os.exists(mod_path) {
println('Ошибка Vipcode [строка ${idx + 1}]: модуль "${mod_path}" не найден!')
return none
}
mod_code := os.read_file(mod_path) or { return none }
for m_line in mod_code.split_into_lines() { result << m_line }
} else { result << raw_line }
}
return result
}

fn main() {
if os.args.len < 2 {
println('Vipcode 1.0 — официальный релиз компилятора')
println('Использование:')
println('  vipc <файл.vpc>      — скомпилировать в нативный бинарник')
println('  vipc run <файл.vpc>  — скомпилировать и сразу запустить')
println('  vipc --version       — показать версию')
return
}
if os.args[1] == '--version' || os.args[1] == '-v' {
println('Vipcode 1.0.0 (Native C/V backend)')
return
}

mut run_after := false
mut source_file := os.args[1]
if os.args[1] == 'run' {
if os.args.len < 3 {
println('Ошибка: укажите .vpc файл после "vipc run"')
return
}
run_after = true
source_file = os.args[2]
}

if !source_file.ends_with('.vpc') {
println('Ошибка: файл должен иметь расширение .vpc')
return
}
if !os.exists(source_file) {
println('Ошибка: файл "${source_file}" не найден!')
return
}

lines := resolve_imports(source_file) or { return }
mut c_includes := ''
mut c_flags := []string{}
mut structs_code := ''
mut funcs_code := ''
mut main_code := ''
mut in_func := false
mut cur_func_err := false
mut in_struct := false
mut cur_struct_name := ''
mut cur_struct_fields := []StructField{}
mut structs := map[string]StructDef{}
mut stack := []Block{}
mut global_vars := []string{}
mut local_vars := []string{}
mut str_vars := []string{}
mut arr_vars := []string{}
mut funcs := []string{}
mut err_funcs := []string{}

for i, raw_line in lines {
line := raw_line.trim_space()
line_num := i + 1
if line == '' || line.starts_with('#') { continue }

if line.starts_with('c_include ') {
mut inc := line[10..].trim_space()
if inc.starts_with('"') && inc.ends_with('"') && inc.len >= 2 {
inc = inc[1..inc.len - 1]
}
c_includes += '#include ${inc}\n'
continue
}
if line.starts_with('c_flag ') {
mut flg := line[7..].trim_space()
if flg.starts_with('"') && flg.ends_with('"') && flg.len >= 2 {
flg = flg[1..flg.len - 1]
}
c_flags << flg
continue
}

if line.starts_with('struct ') {
cur_struct_name = line[7..].trim_space()
cur_struct_fields = []StructField{}
in_struct = true
stack << Block{'struct'}
continue
}
if in_struct {
if line == 'end' {
stack.pop()
structs[cur_struct_name] = StructDef{ name: cur_struct_name, fields: cur_struct_fields.clone() }
structs_code += 'typedef struct {\n'
for f in cur_struct_fields {
structs_code += if f.is_str { '    const char* ${f.name};\n' } else { '    double ${f.name};\n' }
}
structs_code += '} ${cur_struct_name};\n\n'
in_struct = false
continue
} else if line.contains('=') {
eq_idx := line.index('=') or { 0 }
fname := line[..eq_idx].trim_space()
fval := line[eq_idx + 1..].trim_space()
cur_struct_fields << StructField{ name: fname, is_str: fval.starts_with('"') && fval.ends_with('"'), def_val: fval }
continue
}
}

mut cur_code := if in_func { funcs_code } else { main_code }
mut cur_vars := if in_func { local_vars.clone() } else { global_vars.clone() }

if line.starts_with('c_call ') {
call_code := line[7..].trim_space()
cur_code += '    ${call_code};\n'
} else if line.starts_with('function ') && (line.ends_with(')') || line.ends_with('!')) {
mut can_fail := false
mut clean_line := line
if line.ends_with('!') {
can_fail = true
clean_line = line[..line.len - 1].trim_space()
}
sig := clean_line[9..clean_line.len - 1]
open_idx := sig.index('(') or { return }
fname := sig[..open_idx].trim_space()
raw_params := sig[open_idx + 1..].trim_space()
funcs << fname
if can_fail { err_funcs << fname }
in_func = true
cur_func_err = can_fail
local_vars = []string{}
stack << Block{'function'}
mut c_params := []string{}
if raw_params != '' {
for p in raw_params.split(',') {
pname := p.trim_space()
local_vars << pname
c_params << 'double ${pname}'
}
}
if can_fail { funcs_code += 'VipRes ${fname}(${c_params.join(", ")}) {\n' }
else { funcs_code += 'double ${fname}(${c_params.join(", ")}) {\n' }
continue
} else if line.starts_with('error ') {
if !in_func || !cur_func_err {
println('Ошибка Vipcode [строка ${line_num}]: "error" можно вызывать только внутри функции со знаком "!".')
return
}
msg := line[6..].trim_space()
cur_code += '    return (VipRes){1, 0, ${msg}};\n'
} else if line.starts_with('return ') {
expr := line[7..].trim_space()
if !check_expr_vars(expr, cur_vars, funcs, line_num, line) { return }
if in_func && cur_func_err { cur_code += '    return (VipRes){0, ${expr}, ""};\n' }
else { cur_code += '    return ${expr};\n' }
}
        else if line.starts_with('save(') && line.ends_with(')') {
inner := line[5..line.len - 1].trim_space()
comma_idx := inner.index(',') or { return }
cur_code += '    vip_save(${inner[..comma_idx].trim_space()}, (double)(${inner[comma_idx + 1..].trim_space()}));\n'
} else if line.starts_with('print(') && line.ends_with(')') {
inner := line[6..line.len - 1].trim_space()
if (inner.starts_with('"') && inner.ends_with('"')) || inner in str_vars {
cur_code += '    printf("%s\\n", ${inner});\n'
} else {
if !check_expr_vars(inner, cur_vars, funcs, line_num, line) { return }
cur_code += '    printf("%g\\n", (double)(${inner}));\n'
}
} else if line.starts_with('if ') {
raw_cond := line[3..].trim_space()
if !check_expr_vars(raw_cond, cur_vars, funcs, line_num, line) { return }
cur_code += '    if (${format_cond(raw_cond, str_vars)}) {\n'
stack << Block{'if'}
} else if line.starts_with('while ') {
raw_cond := line[6..].trim_space()
if !check_expr_vars(raw_cond, cur_vars, funcs, line_num, line) { return }
cur_code += '    while (${format_cond(raw_cond, str_vars)}) {\n'
stack << Block{'while'}
} else if line == 'end' {
last := stack.pop()
if last.kind == 'function' {
if cur_func_err { funcs_code += '    return (VipRes){0, 0, ""};\n}\n\n' }
else { funcs_code += '    return 0;\n}\n\n' }
in_func = false
cur_func_err = false
continue
} else { cur_code += '    }\n' }
} else if line.contains('=') && !line.contains('==') && !line.contains('!=') && !line.contains('<=') && !line.contains('>=') {
eq_idx := line.index('=') or { 0 }
left_side := line[..eq_idx].trim_space()
expr := line[eq_idx + 1..].trim_space()

mut has_err_call := false
for ef in err_funcs {
if expr.contains('${ef}(') { has_err_call = true }
}
if has_err_call && !expr.contains(' catch ') {
println('Ошибка Vipcode [строка ${line_num}]: функция с "!" может вернуть ошибку!')
println('  ${line_num} | ${line}')
println('      ^ Zig-защита: добавьте "catch <значение>" в конце строки.')
return
}

if expr.starts_with('c_call ') {
c_expr := expr[7..].trim_space()
if left_side in cur_vars { cur_code += '    ${left_side} = (double)(${c_expr});\n' }
else { cur_vars << left_side; cur_code += '    double ${left_side} = (double)(${c_expr});\n' }
} else if expr.contains(' catch ') {
c_parts := expr.split(' catch ')
call_part := c_parts[0].trim_space()
fallback := c_parts[1].trim_space()
if !check_expr_vars(call_part, cur_vars, funcs, line_num, line) { return }
tmp := '_vip_r_${line_num}'
cur_code += '    VipRes ${tmp} = ${call_part};\n'
cur_code += '    if (${tmp}.err) { printf("[Перехват ошибки]: %s\\n", ${tmp}.msg); }\n'
val_c := '(${tmp}.err ? (double)(${fallback}) : ${tmp}.val)'
if left_side in cur_vars { cur_code += '    ${left_side} = ${val_c};\n' }
else { cur_vars << left_side; cur_code += '    double ${left_side} = ${val_c};\n' }
} else if expr.ends_with('()') && expr[..expr.len - 2] in structs {
sname := expr[..expr.len - 2]
sdef := structs[sname]
mut init_vals := []string{}
for f in sdef.fields {
init_vals << f.def_val
if f.is_str { str_vars << '${left_side}.${f.name}' }
}
cur_vars << left_side
cur_code += '    ${sname} ${left_side} = {${init_vals.join(", ")}};\n'
} else if left_side.contains('.') || (left_side.contains('[') && left_side.ends_with(']')) {
cur_code += '    ${left_side} = ${expr};\n'
} else if expr.starts_with('"') && expr.ends_with('"') {
if left_side in cur_vars { cur_code += '    ${left_side} = ${expr};\n' }
else { cur_vars << left_side; str_vars << left_side; cur_code += '    const char* ${left_side} = ${expr};\n' }
} else if expr.starts_with('[') && expr.ends_with(']') {
inner := expr[1..expr.len - 1].trim_space()
cur_vars << left_side; arr_vars << left_side
cur_code += '    double ${left_side}[] = {${inner}};\n'
} else if expr == 'input()' {
if left_side !in cur_vars { cur_vars << left_side; cur_code += '    double ${left_side} = 0;\n' }
cur_code += '    scanf("%lf", &${left_side});\n'
} else if expr.starts_with('load(') && expr.ends_with(')') {
fname_arg := expr[5..expr.len - 1].trim_space()
if left_side in cur_vars { cur_code += '    ${left_side} = vip_load(${fname_arg});\n' }
else { cur_vars << left_side; cur_code += '    double ${left_side} = vip_load(${fname_arg});\n' }
} else if expr.starts_with('rand(') && expr.ends_with(')') {
args := expr[5..expr.len - 1].split(',')
c_rand := '(rand() % ((int)(${args[1].trim_space()}) - (int)(${args[0].trim_space()}) + 1) + (int)(${args[0].trim_space()}))'
if left_side in cur_vars { cur_code += '    ${left_side} = ${c_rand};\n' }
else { cur_vars << left_side; cur_code += '    double ${left_side} = ${c_rand};\n' }
} else {
if !check_expr_vars(expr, cur_vars, funcs, line_num, line) { return }
if left_side in cur_vars { cur_code += '    ${left_side} = ${expr};\n' }
else { cur_vars << left_side; cur_code += '    double ${left_side} = ${expr};\n' }
}
}
if in_func { funcs_code = cur_code; local_vars = cur_vars.clone() }
else { main_code = cur_code; global_vars = cur_vars.clone() }
}
res_struct := 'typedef struct { int err; double val; const char* msg; } VipRes;\n\n'
helpers := 'void vip_save(const char* f, double v) { FILE* fp = fopen(f, "w"); if (fp) { fprintf(fp, "%g", v); fclose(fp); } }\ndouble vip_load(const char* f) { FILE* fp = fopen(f, "r"); double v = 0; if (fp) { fscanf(fp, "%lf", &v); fclose(fp); } return v; }\n\n'
full_c := '#include <stdio.h>\n#include <stdlib.h>\n#include <string.h>\n#include <time.h>\n${c_includes}\n${res_struct}${structs_code}${helpers}${funcs_code}int main() {\n    srand(time(NULL));\n${main_code}    return 0;\n}\n'
out_name := source_file.replace('.vpc', '')
os.write_file('out.c', full_c) or { return }
flags_str := c_flags.join(' ')
res := os.execute('clang out.c -o ${out_name} ${flags_str}')
os.rm('out.c') or {}
if res.exit_code == 0 {
println('[Vipcode 1.0] Успешно собрано: ${if out_name.starts_with('/') { out_name } else { './' + out_name }}')
if run_after {
run_res := os.execute('${if out_name.starts_with('/') { out_name } else { './' + out_name }}')
print(run_res.output)
}
} else { println('[Vipcode] Ошибка сборки C:\n${res.output}') }
}
