using System;
using System.IO;
using System.Reflection;
using System.Collections;
public class Program {
 public static int Main(string[] args) {
  var a=Assembly.LoadFrom(args[0]); var type=a.GetType("MoonSharp.Interpreter.Script");
  var lua=Activator.CreateInstance(type);
  var table=a.GetType("MoonSharp.Interpreter.Table");
  int exitCode=0;
  try { type.GetMethod("DoString",new Type[]{typeof(string),table,typeof(string)}).Invoke(lua,new object[]{File.ReadAllText(args[1]),null,args[1]}); }
  catch(Exception e) { Console.WriteLine(e.InnerException ?? e);exitCode=1; }
  var globals=type.GetProperty("Globals").GetValue(lua,null);
  var output=table.GetMethod("Get",new Type[]{typeof(string)}).Invoke(globals,new object[]{"outputs"});
  var values=output.GetType().GetProperty("Table").GetValue(output,null);
  foreach(var value in (IEnumerable)table.GetProperty("Values").GetValue(values,null))
   Console.WriteLine(value.GetType().GetMethod("ToPrintString").Invoke(value,null));
  return exitCode;
 }
}
