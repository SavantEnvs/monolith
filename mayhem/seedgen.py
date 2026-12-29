#!/usr/bin/env python3
"""Generate the seed SQLite DBs for the monolith_query targets (run once; outputs are committed)."""
import re, sqlite3, sys, pathlib
root = pathlib.Path(sys.argv[1])
schema_py = (root / "Scripts/source_indexer/db/schema.py").read_text()
ddl = re.search(r'_DDL = """(.*?)"""', schema_py, re.S).group(1)
trig = re.search(r'_TRIGGERS = """(.*?)"""', schema_py, re.S).group(1)
idx = (root / "Source/MonolithIndex/Private/MonolithIndexDatabase.cpp").read_text()
cs = (root / "Source/MonolithReflectionIntel/Private/CppReflect/CppReflectSchema.cpp").read_text()

def mk(path):
    p = pathlib.Path(path)
    p.parent.mkdir(parents=True, exist_ok=True)
    if p.exists(): p.unlink()
    return sqlite3.connect(p)

c = mk(sys.argv[2])
c.executescript(ddl); c.executescript(trig)
c.executescript("""
INSERT INTO modules(name,path,module_type) VALUES('Engine','Runtime/Engine','Runtime');
INSERT INTO files(path,module_id,file_type,line_count) VALUES('Engine/Source/Runtime/Engine/Classes/GameFramework/Actor.h',1,'header',10);
INSERT INTO symbols(name,qualified_name,kind,file_id,line_start,line_end,access,signature,docstring)
 VALUES('AActor','AActor','class',1,3,9,'public','class AActor : public UObject','Base class of placeable objects'),
       ('UObject','UObject','class',1,1,2,'public','class UObject','Root'),
       ('GetActorLocation','AActor::GetActorLocation','function',1,5,5,'public','FVector GetActorLocation() const','Returns location');
INSERT INTO inheritance(child_id,parent_id) VALUES(1,2);
INSERT INTO source_fts(file_id,line_number,text) VALUES(1,5,'FVector GetActorLocation() const');
""")
# reflect tables: extract SQL string literals from the schema .cpp
for m in re.finditer(r'"(CREATE TABLE IF NOT EXISTS reflect_[^;]*;)"\s*\n?\s*\);', cs):
    pass
stmts = re.findall(r'TEXT\((.*?)\)\s*;\s*\}', cs, re.S)
for s in stmts:
    sql = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', s))
    if sql.strip().upper().startswith("CREATE"):
        try: c.executescript(sql)
        except Exception as e: print("skip", e, sql[:60])
c.executescript("""
INSERT OR IGNORE INTO reflect_uclasses(class_name,module_name,parent_class,source_path,source_line,flags) VALUES('AMyActor','Game','AActor','Source/Game/MyActor.h',12,'Blueprintable');
INSERT OR IGNORE INTO reflect_uproperties(owning_class,property_name,property_type,cpp_module,blueprint_visibility,specifiers,source_line) VALUES('AMyActor','Health','Float','Game','BlueprintReadWrite','EditAnywhere',14);
INSERT OR IGNORE INTO reflect_ufunctions(owning_class,function_name,return_type,blueprint_callable,cpp_module,specifiers,source_line) VALUES('AMyActor','Fire','void',1,'Game','BlueprintCallable',20);
""")
c.commit(); c.close()

c = mk(sys.argv[3])
sql = re.search(r'R"SQL\((.*?)\)SQL"', idx, re.S)
body = sql.group(1) if sql else None
print("project schema raw literal:", bool(body))
if body:
    c.executescript(body)
    c.executescript("""
INSERT INTO assets(package_path,asset_name,asset_class,module_name,description) VALUES('/Game/BP/BP_Hero','BP_Hero','Blueprint','Game','Hero character'),('/Game/Mat/M_Wall','M_Wall','Material','Game','Wall material');
INSERT INTO nodes(asset_id,node_type,node_name,node_class) VALUES(1,'Event','BeginPlay','K2Node_Event');
INSERT INTO dependencies(source_asset_id,target_asset_id) VALUES(1,2);
""")
c.commit(); c.close()
