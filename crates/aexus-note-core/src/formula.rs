//! Safe formula parsing and evaluation; no script engine or external execution.
mod dates;
mod evaluate;
mod value;
pub(crate) use value::{local_datetime, parse_date, start_of_day, ResultValue};

use std::collections::VecDeque;
use std::sync::{Arc, Mutex, OnceLock};

#[derive(Clone,Debug,PartialEq)]
enum Token{
    Number(f64),Text(String),Identifier(String),Op(String),
    LeftParen,RightParen,LeftBracket,RightBracket,Comma,Question,Colon,End
}

#[derive(Debug)]
enum Expr{
    Literal(ResultValue),Identifier(String),List(Vec<Expr>),
    Unary(String,Box<Expr>),Binary(Box<Expr>,Vec<(String,Expr)>),
    Ternary(Box<Expr>,Box<Expr>,Box<Expr>),Call(String,Vec<Expr>)
}

type Parsed = std::result::Result<Arc<Expr>,String>;
struct CacheEntry{source:String,parsed:Parsed,cost:usize}
#[derive(Default)]
struct AstCache{entries:VecDeque<CacheEntry>,bytes:usize}
static CACHE:OnceLock<Mutex<AstCache>>=OnceLock::new();
const MAX_DEPTH:usize=128;
const CACHE_BYTES:usize=4*1024*1024;

pub(crate) fn evaluate(expression:&str,now:f64,lookup:&mut dyn FnMut(&str)->ResultValue)->ResultValue{
    let source=expression.trim();
    if source.is_empty(){return ResultValue::Null;}
    match parsed(source){
        Ok(ast)=>evaluate::evaluate(&ast,now,lookup,0),
        Err(message)=>ResultValue::Error(message),
    }
}

fn parsed(source:&str)->Parsed{
    let cache=CACHE.get_or_init(||Mutex::new(AstCache::default()));
    if let Ok(mut cache)=cache.lock(){
        if let Some(index)=cache.entries.iter().position(|entry|entry.source==source){
            if let Some(entry)=cache.entries.remove(index){
                let parsed=entry.parsed.clone();cache.entries.push_front(entry);return parsed;
            }
        }
    }
    let result=tokenize(source).and_then(|tokens|{
        let mut parser=Parser{tokens,cursor:0};
        let expression=parser.expression(0)?;
        if parser.peek()!=Token::End{return Err("Unexpected token near end of formula".into());}
        Ok(Arc::new(expression))
    });
    let cost=source.len().saturating_mul(64).saturating_add(256);
    if cost<=CACHE_BYTES{
        if let Ok(mut cache)=cache.lock(){
            while !cache.entries.is_empty()&&(cache.entries.len()>=256||cache.bytes+cost>CACHE_BYTES){
                if let Some(entry)=cache.entries.pop_back(){cache.bytes=cache.bytes.saturating_sub(entry.cost);}
            }
            cache.bytes+=cost;
            cache.entries.push_front(CacheEntry{source:source.into(),parsed:result.clone(),cost});
        }
    }
    result
}

fn tokenize(source:&str)->std::result::Result<Vec<Token>,String>{
    let chars=source.chars().collect::<Vec<_>>();
    let mut index=0;let mut result=Vec::new();
    while index<chars.len(){
        let ch=chars[index];
        if ch.is_whitespace(){index+=1;continue;}
        let simple=match ch{
            '('=>Some(Token::LeftParen),')'=>Some(Token::RightParen),'['=>Some(Token::LeftBracket),']'=>Some(Token::RightBracket),
            ','=>Some(Token::Comma),'?'=>Some(Token::Question),':'=>Some(Token::Colon),_=>None
        };
        if let Some(token)=simple{result.push(token);index+=1;continue;}
        if ch=='"'||ch=='\''{
            let quote=ch;index+=1;let mut text=String::new();let mut closed=false;
            while index<chars.len(){
                let next=chars[index];
                if next=='\\'&&index+1<chars.len(){
                    index+=1;text.push(match chars[index]{'n'=>'\n','t'=>'\t','r'=>'\r',other=>other});index+=1;continue;
                }
                if next==quote{index+=1;closed=true;break;}
                text.push(next);index+=1;
            }
            if !closed{return Err("Unterminated string literal".into());}
            result.push(Token::Text(text));continue;
        }
        if ch.is_ascii_digit()||(ch=='.'&&chars.get(index+1).is_some_and(char::is_ascii_digit)){
            let mut text=String::new();let mut dot=false;
            while index<chars.len()&&(chars[index].is_ascii_digit()||(chars[index]=='.'&&!dot)){
                if chars[index]=='.'{dot=true;}
                text.push(chars[index]);index+=1;
            }
            let number=text.parse::<f64>().map_err(|_|format!("Invalid number '{text}'"))?;
            result.push(Token::Number(number));continue;
        }
        if let Some(next)=chars.get(index+1){
            let operator=format!("{ch}{next}");
            if ["==","!=","<=",">=","&&","||","<>"].contains(&operator.as_str()){
                result.push(Token::Op(if operator=="<>"{"!=".into()}else{operator}));index+=2;continue;
            }
        }
        if "+-*/%^<>=!".contains(ch){
            result.push(Token::Op(if ch=='='{"==".into()}else{ch.to_string()}));index+=1;continue;
        }
        if ch.is_alphabetic()||ch=='_'||ch=='$'{
            let mut identifier=String::new();
            while index<chars.len()&&(chars[index].is_alphanumeric()||chars[index]=='_'||chars[index]=='$'){
                identifier.push(chars[index]);index+=1;
            }
            let token=match identifier.to_lowercase().as_str(){
                "and"=>Token::Op("&&".into()),"or"=>Token::Op("||".into()),
                "not" if chars.get(index)!=Some(&'(')=>Token::Op("!".into()),
                _=>Token::Identifier(identifier)
            };
            result.push(token);continue;
        }
        return Err(format!("Unexpected character '{ch}'"));
    }
    result.push(Token::End);Ok(result)
}

struct Parser{tokens:Vec<Token>,cursor:usize}
impl Parser{
    fn peek(&self)->Token{self.tokens.get(self.cursor).cloned().unwrap_or(Token::End)}
    fn advance(&mut self)->Token{let token=self.peek();self.cursor=self.cursor.saturating_add(1);token}
    fn depth(depth:usize)->std::result::Result<(),String>{
        if depth>MAX_DEPTH{Err("Formula nesting is too deep".into())}else{Ok(())}
    }
    fn expression(&mut self,depth:usize)->std::result::Result<Expr,String>{
        Self::depth(depth)?;
        let condition=self.binary(0,depth+1)?;
        if self.peek()!=Token::Question{return Ok(condition);}
        self.advance();let positive=self.expression(depth+1)?;
        if self.advance()!=Token::Colon{return Err("Expected ':' in conditional expression".into());}
        Ok(Expr::Ternary(Box::new(condition),Box::new(positive),Box::new(self.expression(depth+1)?)))
    }
    fn binary(&mut self,level:usize,depth:usize)->std::result::Result<Expr,String>{
        Self::depth(depth)?;
        let operators:&[&[&str]]=&[&["||"],&["&&"],&["==","!="],&["<","<=",">",">="],&["+","-"],&["*","/","%"]];
        if level>=operators.len(){return self.power(depth+1);}
        // Keep a left-associative run flat. A long sum otherwise builds an
        // unbounded Box chain during parsing, even before evaluation can reject it.
        let left=self.binary(level+1,depth+1)?;
        let mut tail=Vec::new();
        while let Token::Op(operator)=self.peek(){
            if !operators[level].contains(&operator.as_str()){break;}
            self.advance();
            tail.push((operator,self.binary(level+1,depth+1)?));
        }
        if tail.is_empty(){Ok(left)}else{Ok(Expr::Binary(Box::new(left),tail))}
    }
    fn power(&mut self,depth:usize)->std::result::Result<Expr,String>{
        Self::depth(depth)?;
        let left=self.unary(depth+1)?;
        if self.peek()!=Token::Op("^".into()){return Ok(left);}
        self.advance();Ok(Expr::Binary(Box::new(left),vec![("^".into(),self.power(depth+1)?)]))
    }
    fn unary(&mut self,depth:usize)->std::result::Result<Expr,String>{
        Self::depth(depth)?;
        if let Token::Op(operator)=self.peek(){
            if ["-","+","!"].contains(&operator.as_str()){
                self.advance();let expression=self.unary(depth+1)?;
                return Ok(if operator=="+"{expression}else{Expr::Unary(operator,Box::new(expression))});
            }
        }
        self.primary(depth+1)
    }
    fn delimited(&mut self,closing:Token,depth:usize)->std::result::Result<Vec<Expr>,String>{
        let mut items=Vec::new();
        if self.peek()!=closing{
            loop{
                items.push(self.expression(depth+1)?);
                if self.peek()!=Token::Comma{break;}
                self.advance();
            }
        }
        if self.advance()!=closing{return Err("Expected closing delimiter".into());}
        Ok(items)
    }
    fn primary(&mut self,depth:usize)->std::result::Result<Expr,String>{
        Self::depth(depth)?;
        match self.advance(){
            Token::Number(number)=>Ok(Expr::Literal(ResultValue::Number(number))),
            Token::Text(text)=>Ok(Expr::Literal(ResultValue::Text(text))),
            Token::LeftParen=>{
                let value=self.expression(depth+1)?;
                if self.advance()!=Token::RightParen{return Err("Expected closing ')'".into());}
                Ok(value)
            }
            Token::LeftBracket=>Ok(Expr::List(self.delimited(Token::RightBracket,depth+1)?)),
            Token::Identifier(identifier)=>{
                if self.peek()==Token::LeftParen{
                    self.advance();return Ok(Expr::Call(identifier,self.delimited(Token::RightParen,depth+1)?));
                }
                Ok(match identifier.to_lowercase().as_str(){
                    "true"=>Expr::Literal(ResultValue::Boolean(true)),"false"=>Expr::Literal(ResultValue::Boolean(false)),
                    "null"|"nil"=>Expr::Literal(ResultValue::Null),
                    "pi"=>Expr::Literal(ResultValue::Number(std::f64::consts::PI)),
                    "e"=>Expr::Literal(ResultValue::Number(std::f64::consts::E)),
                    _=>Expr::Identifier(identifier)
                })
            }
            _=>Err("Unexpected token in formula".into())
        }
    }
}
