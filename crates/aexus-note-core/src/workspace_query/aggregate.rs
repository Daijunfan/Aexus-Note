use crate::formula::ResultValue;
use serde_json::{json,Value};
use std::collections::HashSet;

pub(super) fn summarize(field:&str,function:&str,values:&[ResultValue])->Value{
    let total=values.len();
    let count_filled=values.iter().filter(|v|!v.empty()).count();
    let checked=values.iter().filter(|v|v.truthy()).count();
    let percentage=|count:usize|if total==0{0.0}else{count as f64/total as f64*100.0};
    let (number,text)=match function{
        "none"=>(None,String::new()),
        "count"|"countAll"=>count(total),
        "count_values"|"countValues"=>count(count_filled),
        "empty"|"countEmpty"=>count(total-count_filled),
        "count_unique"|"countUnique"=>{
            let mut unique=HashSet::new();
            for value in values.iter().filter(|v|!v.empty()){
                if let ResultValue::List(list)=value{
                    for value in list.iter().filter(|v|!v.empty()){unique.insert(value.text().to_lowercase());}
                }else{unique.insert(value.text().to_lowercase());}
            }
            count(unique.len())
        }
        "percent_filled"|"percentNotEmpty"=>percent(percentage(count_filled)),
        "percent_empty"|"percentEmpty"=>percent(percentage(total-count_filled)),
        "checked"|"checkedCount"=>count(checked),
        "unchecked"|"uncheckedCount"=>count(total-checked),
        "checked_percent"|"checkedPercent"=>percent(percentage(checked)),
        "sum"|"average"|"median"|"min"|"max"|"range"=>{
            let mut numbers=values.iter().filter(|v|!v.empty()).filter_map(ResultValue::number).collect::<Vec<_>>();
            if numbers.is_empty(){(Some(0.0),"0".into())}
            else{
                let number=match function{
                    "sum"=>numbers.iter().sum(),"average"=>numbers.iter().sum::<f64>()/numbers.len() as f64,
                    "min"=>numbers.iter().copied().fold(f64::INFINITY,f64::min),
                    "max"=>numbers.iter().copied().fold(f64::NEG_INFINITY,f64::max),
                    "range"=>numbers.iter().copied().fold(f64::NEG_INFINITY,f64::max)-numbers.iter().copied().fold(f64::INFINITY,f64::min),
                    _=>{numbers.sort_by(f64::total_cmp);let middle=numbers.len()/2;
                        if numbers.len()%2==1{numbers[middle]}else{(numbers[middle-1]+numbers[middle])/2.0}}
                };
                (Some(number),ResultValue::Number(number).text())
            }
        }
        _=>(None,format!("#ERROR: Unknown summary '{function}'"))
    };
    let label=match function{
        "count"|"countAll"=>"Count","count_values"|"countValues"|"percent_filled"|"percentNotEmpty"=>"Filled",
        "count_unique"|"countUnique"=>"Unique","empty"|"countEmpty"|"percent_empty"|"percentEmpty"=>"Empty",
        "checked"|"checkedCount"|"checked_percent"|"checkedPercent"=>"Done","unchecked"|"uncheckedCount"=>"Open",
        "sum"=>"Sum","average"=>"Average","median"=>"Median","min"=>"Min","max"=>"Max","range"=>"Range",_=>""
    };
    json!({"field":field,"function":function,"numericValue":number,"formattedValue":text,
        "labelAndValue":if label.is_empty(){String::new()}else{format!("{label} {text}")}})
}

fn count(count:usize)->(Option<f64>,String){(Some(count as f64),count.to_string())}
fn percent(number:f64)->(Option<f64>,String){
    (Some(number),if (number.round()-number).abs()<0.05{format!("{number:.0}%")}else{format!("{number:.1}%")})
}
