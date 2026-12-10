use super::value::{local_datetime,start_of_day};
use super::ResultValue;
use chrono::{Datelike,Days,Duration,Months};

pub(super) fn call(name:&str,values:&[ResultValue],now:f64)->ResultValue{
    let first=values.first().cloned().unwrap_or(ResultValue::Null);
    match name{
        "now"=>ResultValue::Date(now),
        "today"=>start_of_day(now).map(ResultValue::Date).unwrap_or(ResultValue::Null),
        "parsedate"=>first.date().map(ResultValue::Date).unwrap_or(ResultValue::Null),
        "timestamp"=>ResultValue::Number(first.date().map(|d|(d*1000.0).floor()).unwrap_or(0.0)),
        "fromtimestamp"=>first.number().map(|n|ResultValue::Date(n/1000.0)).unwrap_or(ResultValue::Null),
        "year"|"month"|"day"|"date"=>{
            let Some(date)=first.date().and_then(local_datetime)else{return ResultValue::Number(0.0);};
            ResultValue::Number(match name{"year"=>f64::from(date.year()),"month"=>f64::from(date.month()),_=>f64::from(date.day())})
        }
        "dateadd"|"datesubtract"=>{
            if values.len()<3{return ResultValue::Null;}
            let Some(date)=first.date().and_then(local_datetime)else{return ResultValue::Null;};
            let mut amount=values[1].number().unwrap_or(0.0) as i64;
            if name=="datesubtract"{amount=amount.saturating_neg();}
            let unit=values[2].text().to_lowercase();
            let result=match unit.as_str(){
                "year"|"years"|"quarter"|"quarters"|"month"|"months"=>{
                    let multiple=if unit.starts_with("year"){12}else if unit.starts_with("quarter"){3}else{1};
                    let count=amount.unsigned_abs().checked_mul(multiple).and_then(|n|u32::try_from(n).ok());
                    count.and_then(|count|if amount<0{date.checked_sub_months(Months::new(count))}else{date.checked_add_months(Months::new(count))})
                }
                "hour"|"hours"=>Duration::try_hours(amount).and_then(|d|date.checked_add_signed(d)),
                "minute"|"minutes"=>Duration::try_minutes(amount).and_then(|d|date.checked_add_signed(d)),
                _=>{
                    let multiple=if unit=="week"||unit=="weeks"{7}else{1};
                    amount.unsigned_abs().checked_mul(multiple).and_then(|count|
                        if amount<0{date.checked_sub_days(Days::new(count))}else{date.checked_add_days(Days::new(count))})
                }
            };
            result.map(|date|ResultValue::Date(date.timestamp_millis() as f64/1000.0)).unwrap_or(ResultValue::Date(date.timestamp_millis() as f64/1000.0))
        }
        "datebetween"=>{
            if values.len()<3{return ResultValue::Number(0.0);}
            let Some(first)=first.date().and_then(local_datetime)else{return ResultValue::Number(0.0);};
            let Some(second)=values[1].date().and_then(local_datetime)else{return ResultValue::Number(0.0);};
            let unit=values[2].text().to_lowercase();
            let days=first.date_naive().signed_duration_since(second.date_naive()).num_days();
            let mut months=i64::from(first.year()-second.year())*12+i64::from(first.month())-i64::from(second.month());
            if let Ok(count)=u32::try_from(months.unsigned_abs()){
                let boundary=if months<0{second.checked_sub_months(Months::new(count))}
                    else{second.checked_add_months(Months::new(count))};
                if boundary.is_some_and(|boundary|months>0&&boundary>first){months-=1;}
                if boundary.is_some_and(|boundary|months<0&&boundary<first){months+=1;}
            }
            let elapsed=first.timestamp() as f64-second.timestamp() as f64+
                (f64::from(first.timestamp_subsec_nanos())-f64::from(second.timestamp_subsec_nanos()))/1_000_000_000.0;
            ResultValue::Number(match unit.as_str(){
                "year"|"years"=>(months/12) as f64,
                "month"|"months"=>months as f64,
                "week"|"weeks"=>(days/7) as f64,
                "hour"|"hours"=>elapsed/3600.0,
                "minute"|"minutes"=>elapsed/60.0,
                _=>days as f64
            }.trunc())
        }
        "formatdate"=>{
            let Some(date)=first.date().and_then(local_datetime)else{return ResultValue::Text(String::new());};
            let raw=values.get(1).map(ResultValue::text).unwrap_or_else(||"YYYY-MM-DD".into());
            let pattern=format_pattern(&raw);
            ResultValue::Text(date.format(&pattern).to_string())
        }
        _=>ResultValue::Error(format!("Unknown date function '{name}'"))
    }
}

fn format_pattern(raw:&str)->String{
    let raw=raw.replace("YYYY","yyyy").replace("DD","dd");
    let tokens=[
        ("yyyy","%Y"),("yy","%y"),("MMMM","%B"),("MMM","%b"),("MM","%m"),("M","%-m"),
        ("EEEE","%A"),("EEE","%a"),("dd","%d"),("d","%-d"),
        ("HH","%H"),("H","%-H"),("hh","%I"),("h","%-I"),("mm","%M"),("m","%-M"),("ss","%S"),("s","%-S"),
        ("a","%p"),("ZZZZZ","%:z"),("Z","%z")
    ];
    let mut remaining=raw.as_str();let mut result=String::new();let mut quoted=false;
    while !remaining.is_empty(){
        if remaining.starts_with('\''){
            quoted = !quoted;remaining=&remaining[1..];continue;
        }
        if !quoted{
            if let Some((token,replacement))=tokens.iter().find(|(token,_)|remaining.starts_with(token)){
                result.push_str(replacement);remaining=&remaining[token.len()..];continue;
            }
        }
        let Some(ch)=remaining.chars().next()else{break;};
        if ch=='%'{result.push('%');}
        result.push(ch);remaining=&remaining[ch.len_utf8()..];
    }
    result
}
