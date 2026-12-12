use super::{Expr, ResultValue, MAX_DEPTH};
use regex::Regex;
use std::cmp::Ordering;
use unicode_segmentation::UnicodeSegmentation;

pub(super) fn evaluate(node:&Expr,now:f64,lookup:&mut dyn FnMut(&str)->ResultValue,depth:usize)->ResultValue{
    if depth>MAX_DEPTH{return ResultValue::Error("Formula evaluation is too deep".into());}
    match node{
        Expr::Literal(value)=>value.clone(),
        Expr::Identifier(name)=>lookup(name),
        Expr::List(expressions)=>{
            let mut values=Vec::new();
            for expression in expressions{
                let value=evaluate(expression,now,lookup,depth+1);
                if matches!(value,ResultValue::Error(_)){return value;}
                values.push(value);
            }
            ResultValue::List(values)
        }
        Expr::Unary(operator,expression)=>{
            let value=evaluate(expression,now,lookup,depth+1);
            if matches!(value,ResultValue::Error(_)){return value;}
            match operator.as_str(){
                "!"=>ResultValue::Boolean(!value.truthy()),
                "-"=>value.number().map(|n|ResultValue::Number(-n)).unwrap_or_else(||ResultValue::Error("Unary '-' expects a number".into())),
                _=>value
            }
        }
        Expr::Ternary(condition,positive,negative)=>{
            let condition=evaluate(condition,now,lookup,depth+1);
            if matches!(condition,ResultValue::Error(_)){return condition;}
            evaluate(if condition.truthy(){positive}else{negative},now,lookup,depth+1)
        }
        Expr::Binary(left,tail)=>{
            // Preserve the depth budget and evaluation order of the original
            // left-associated tree without recursively walking its left spine.
            let mut value=evaluate(left,now,lookup,depth+tail.len());
            for (index,(operator,right)) in tail.iter().enumerate(){
                if matches!(value,ResultValue::Error(_)){return value;}
                if operator=="&&"&&!value.truthy(){return ResultValue::Boolean(false);}
                if operator=="||"&&value.truthy(){return ResultValue::Boolean(true);}
                let rhs=evaluate(right,now,lookup,depth+tail.len()-index);
                if matches!(rhs,ResultValue::Error(_)){return rhs;}
                value=if operator=="&&"||operator=="||"{ResultValue::Boolean(rhs.truthy())}
                    else{binary(operator,&value,&rhs)};
            }
            value
        }
        Expr::Call(name,args)=>call(name,args,now,lookup,depth+1)
    }
}

pub(super) fn equal(left:&ResultValue,right:&ResultValue)->bool{
    match (left,right){
        (ResultValue::Number(a),ResultValue::Number(b))=>(a-b).abs()<1e-9,
        (ResultValue::Date(a),ResultValue::Date(b))=>(a-b).abs()<0.001,
        _=>(left.empty()&&right.empty())||left==right
    }
}

fn compare(left:&ResultValue,right:&ResultValue)->Ordering{
    if let ResultValue::Date(left)=left{
        if let Some(right)=right.date(){return left.total_cmp(&right);}
    }
    if let (Some(left),Some(right))=(left.number(),right.number()){return left.total_cmp(&right);}
    left.text().to_lowercase().cmp(&right.text().to_lowercase())
}

fn binary(operator:&str,left:&ResultValue,right:&ResultValue)->ResultValue{
    let lhs=left.number().unwrap_or(0.0);let rhs=right.number().unwrap_or(0.0);
    match operator{
        "=="=>ResultValue::Boolean(equal(left,right)),"!="=>ResultValue::Boolean(!equal(left,right)),
        "<"=>ResultValue::Boolean(compare(left,right).is_lt()),"<="=>ResultValue::Boolean(!compare(left,right).is_gt()),
        ">"=>ResultValue::Boolean(compare(left,right).is_gt()),">="=>ResultValue::Boolean(!compare(left,right).is_lt()),
        "+" if matches!(left,ResultValue::Text(_))||matches!(right,ResultValue::Text(_))=>ResultValue::Text(left.text()+&right.text()),
        "+"=>ResultValue::Number(lhs+rhs),"-"=>ResultValue::Number(lhs-rhs),"*"=>ResultValue::Number(lhs*rhs),
        "/" if rhs==0.0=>ResultValue::Error("Division by zero".into()),
        "/" =>ResultValue::Number(lhs/rhs),
        "%" if rhs==0.0=>ResultValue::Error("Modulo by zero".into()),
        "%"=>ResultValue::Number(lhs%rhs),
        "^"=>{let result=lhs.powf(rhs);if result.is_finite(){ResultValue::Number(result)}else{ResultValue::Error("Invalid power".into())}}
        _=>ResultValue::Error(format!("Unsupported operator '{operator}'")),
    }
}

fn call(name:&str,args:&[Expr],now:f64,lookup:&mut dyn FnMut(&str)->ResultValue,depth:usize)->ResultValue{
    let name=name.to_lowercase();
    if name=="if"{
        if args.len()<2{return ResultValue::Error("if() expects 2 or 3 arguments".into());}
        let condition=evaluate(&args[0],now,lookup,depth+1);
        if matches!(condition,ResultValue::Error(_)){return condition;}
        return if condition.truthy(){evaluate(&args[1],now,lookup,depth+1)}
            else{args.get(2).map(|expr|evaluate(expr,now,lookup,depth+1)).unwrap_or(ResultValue::Null)};
    }
    if name=="ifs"{
        let mut index=0;
        while index+1<args.len(){
            let condition=evaluate(&args[index],now,lookup,depth+1);
            if matches!(condition,ResultValue::Error(_)){return condition;}
            if condition.truthy(){return evaluate(&args[index+1],now,lookup,depth+1);}
            index+=2;
        }
        return args.get(index).map(|expr|evaluate(expr,now,lookup,depth+1)).unwrap_or(ResultValue::Null);
    }
    let mut values=Vec::new();
    for arg in args{
        let value=evaluate(arg,now,lookup,depth+1);
        if matches!(value,ResultValue::Error(_)){return value;}
        values.push(value);
    }
    let first=values.first().cloned().unwrap_or(ResultValue::Null);
    let n0=first.number().unwrap_or(0.0);let s0=first.text();
    let second=values.get(1).cloned().unwrap_or(ResultValue::Null);
    match name.as_str(){
        "prop"=>lookup(&s0),
        "empty"=>ResultValue::Boolean(first.empty()),
        "not"=>ResultValue::Boolean(!first.truthy()),
        "and"=>ResultValue::Boolean(values.iter().all(ResultValue::truthy)),
        "or"=>ResultValue::Boolean(values.iter().any(ResultValue::truthy)),
        "equal"=>ResultValue::Boolean(values.len()>=2&&equal(&first,&second)),
        "unequal"=>ResultValue::Boolean(values.len()>=2&&!equal(&first,&second)),
        "add"|"subtract"|"multiply"=>{
            if values.len()<2{return ResultValue::Number(0.0);}
            binary(match name.as_str(){"add"=>"+","subtract"=>"-",_=>"*"},&first,&second)
        }
        "divide"|"mod"|"pow"=>{
            if values.len()<2{return ResultValue::Error(format!("{name}() requires 2 args"));}
            binary(match name.as_str(){"divide"=>"/","mod"=>"%",_=>"^"},&first,&second)
        }
        "abs"=>ResultValue::Number(n0.abs()),"floor"=>ResultValue::Number(n0.floor()),"ceil"=>ResultValue::Number(n0.ceil()),
        "round"=>{let factor=10_f64.powi(second.number().unwrap_or(0.0).clamp(0.0,8.0) as i32);ResultValue::Number((n0*factor).round()/factor)}
        "sqrt"=>if n0>=0.0{ResultValue::Number(n0.sqrt())}else{ResultValue::Error("sqrt() of negative number".into())},
        "cbrt"=>ResultValue::Number(n0.cbrt()),"exp"=>ResultValue::Number(n0.exp()),
        "ln"|"log10"|"log2"=>{
            if n0<=0.0{return ResultValue::Error(format!("{name}() requires positive number"));}
            ResultValue::Number(match name.as_str(){"ln"=>n0.ln(),"log10"=>n0.log10(),_=>n0.log2()})
        }
        "sign"=>ResultValue::Number(if n0>0.0{1.0}else if n0<0.0{-1.0}else{0.0}),
        "pi"=>ResultValue::Number(std::f64::consts::PI),"e"=>ResultValue::Number(std::f64::consts::E),
        "tonumber"=>ResultValue::Number(n0),
        "min"|"max"|"sum"|"avg"|"mean"|"median"=>aggregate(&name,&values),
        "format"|"tostring"=>ResultValue::Text(s0),
        "concat"|"join"=>{
            if name=="join"&&values.len()>=2{
                if let ResultValue::List(list)=&first{return ResultValue::Text(list.iter().map(ResultValue::text).collect::<Vec<_>>().join(&second.text()));}
            }
            ResultValue::Text(values.iter().map(ResultValue::text).collect())
        }
        "length"=>ResultValue::Number(match first{ResultValue::List(list)=>list.len(),_=>s0.graphemes(true).count()} as f64),
        "lower"=>ResultValue::Text(s0.to_lowercase()),"upper"=>ResultValue::Text(s0.to_uppercase()),
        "trim"=>ResultValue::Text(s0.trim().into()),
        "contains"=>{
            if values.len()<2{return ResultValue::Boolean(false);}
            let needle=second.text().to_lowercase();
            ResultValue::Boolean(if let ResultValue::List(list)=first{
                list.iter().any(|value|value.text().to_lowercase()==needle)
            }else{s0.to_lowercase().contains(&needle)})
        }
        "startswith"|"endswith"=>{
            let text=s0.to_lowercase();let needle=second.text().to_lowercase();
            ResultValue::Boolean(values.len()>=2&&if name=="startswith"{text.starts_with(&needle)}else{text.ends_with(&needle)})
        }
        "replace"|"replaceall"=>{
            if values.len()<3||second.text().is_empty(){return ResultValue::Text(s0);}
            ResultValue::Text(if name=="replace"{s0.replacen(&second.text(),&values[2].text(),1)}else{s0.replace(&second.text(),&values[2].text())})
        }
        "substring"|"slice"=>{
            let chars=s0.graphemes(true).collect::<Vec<_>>();let length=chars.len();
            let start=second.number().unwrap_or(0.0).clamp(0.0,length as f64) as usize;
            let mut end=values.get(2).and_then(ResultValue::number).unwrap_or(length as f64);
            if name=="slice"&&end<0.0{end+=length as f64;}
            let end=end.clamp(start as f64,length as f64) as usize;
            ResultValue::Text(chars[start..end].concat())
        }
        "repeat"=>ResultValue::Text(s0.repeat(second.number().unwrap_or(0.0).clamp(0.0,500.0) as usize)),
        "split"=>{
            if values.len()<2{return ResultValue::List(vec![ResultValue::Text(s0)]);}
            let separator=second.text();
            ResultValue::List(if separator.is_empty(){s0.graphemes(true).map(|s|ResultValue::Text(s.into())).collect()}
                else{s0.split(&separator).map(|s|ResultValue::Text(s.into())).collect()})
        }
        "test"=>ResultValue::Boolean(values.len()>=2&&Regex::new(&second.text()).is_ok_and(|pattern|pattern.is_match(&s0))),
        "at"=>{
            if let ResultValue::List(list)=first{
                let mut index=second.number().unwrap_or(0.0) as i64;
                if index<0{index=index.saturating_add(list.len() as i64);}
                if let Ok(index)=usize::try_from(index){return list.get(index).cloned().unwrap_or(ResultValue::Null);}
            }
            ResultValue::Null
        }
        "first"|"last"=>{
            let list=if let ResultValue::List(list)=first{list}else{values};
            let selected=if name=="first"{list.first().cloned()}else{list.last().cloned()};
            selected.unwrap_or(ResultValue::Null)
        }
        "reverse"=>if let ResultValue::List(mut list)=first{list.reverse();ResultValue::List(list)}
            else{ResultValue::Text(s0.graphemes(true).rev().collect())},
        "unique"=>{
            let mut unique=Vec::new();
            if let ResultValue::List(list)=first{for value in list{if !unique.contains(&value){unique.push(value);}}}
            ResultValue::List(unique)
        }
        "includes"=>ResultValue::Boolean(values.len()>=2&&if let ResultValue::List(list)=first{list.iter().any(|value|equal(value,&second))}else{false}),
        "now"|"today"|"parsedate"|"dateadd"|"datesubtract"|"datebetween"|"formatdate"|"year"|"month"|"day"|"date"|"timestamp"|"fromtimestamp"=>{
            super::dates::call(&name,&values,now)
        }
        _=>ResultValue::Error(format!("Unknown function '{name}'"))
    }
}

fn aggregate(name:&str,values:&[ResultValue])->ResultValue{
    fn flatten(value:&ResultValue,numbers:&mut Vec<f64>){
        if let ResultValue::List(values)=value{for value in values{flatten(value,numbers);}}
        else if let Some(number)=value.number(){numbers.push(number);}
    }
    let mut numbers=Vec::new();for value in values{flatten(value,&mut numbers);}
    if numbers.is_empty(){return ResultValue::Number(0.0);}
    let value=match name{
        "min"=>numbers.iter().copied().fold(f64::INFINITY,f64::min),
        "max"=>numbers.iter().copied().fold(f64::NEG_INFINITY,f64::max),
        "sum"=>numbers.iter().sum(),
        "avg"|"mean"=>numbers.iter().sum::<f64>()/numbers.len() as f64,
        _=>{numbers.sort_by(f64::total_cmp);let mid=numbers.len()/2;
            if numbers.len()%2==1{numbers[mid]}else{(numbers[mid-1]+numbers[mid])/2.0}}
    };
    ResultValue::Number(value)
}
